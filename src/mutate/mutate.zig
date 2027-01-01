//! Mutation testing for Zig. It builds all mutants into one test binary, and runs
//! each mutant in a forked process with only the tests that reach it. See mutate.md.
//!
//! Each program that it starts has a memory limit, so that a mutant or a compiler
//! fault cannot use all the memory of the machine.
//!
//! `toolsx mutate [options] [root.zig]`, with paths relative to the project
//! directory.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const Writer = std.Io.Writer;
const sites = @import("sites.zig");
const select = @import("select.zig");
const memory = @import("memory.zig");
const config_file = @import("../config.zig");
const project_files = @import("../project.zig");
const style = @import("../style.zig");

pub const usage =
    \\usage: toolsx mutate [options] [root.zig]
    \\
    \\  --dir <path>         the project directory (default: .)
    \\  --config <path>      a file in place of toolsx.zon, for its .tools.mutate
    \\  --src <path>         mutate the .zig files under this path (repeatable, default: src)
    \\  --module <name=path> a module that the root imports (repeatable)
    \\  --work <path>        the work directory (default: .zig-cache/mutate)
    \\  --jobs <n>           parallel processes (default: the CPU count)
    \\  --builds <n>         parallel builds of single mutants (default: half of --jobs)
    \\  --memory <MB>        most memory for all programs (default: half of the system memory)
    \\  --build-timeout <s>  most time for the builds of the whole project (default: 600)
    \\  --optimize <mode>    debug or safe (default: debug)
    \\  --zig <path>         the compiler (default: zig)
    \\  --since <git ref>    run only mutants on lines that changed since the ref
    \\  --one-per-line       run at most one mutant for each line
    \\  --only <path:line>   run only the mutants of this line (repeatable)
    \\  --list               list the mutants and stop
    \\
    \\for measurements:
    \\  --alone              one build for each mutant, to compare and to check results
    \\  --all-tests          run all tests for each mutant
    \\  --order <by>         time (default) or file: the order of the tests
    \\  --exec               start a new process image for each mutant
    \\
;

const runner_source = @embedFile("runner.zig");
const memory_source = @embedFile("memory.zig");
const inputs_source = @embedFile("inputs.zig");

const Order = enum { time, file };

pub const Module = struct { name: []const u8, path: []const u8 };

pub const Options = struct {
    root: []const u8 = "",
    dir: []const u8 = ".",
    config: ?[]const u8 = null,
    sources: std.ArrayList([]const u8) = .empty,
    /// The `.paths` of the project's package, used when there is no `--src`.
    package_paths: std.ArrayList([]const u8) = .empty,
    /// The files and directories that get no mutants.
    excluded: []const []const u8 = &.{},
    modules: std.ArrayList(Module) = .empty,
    only: std.ArrayList([]const u8) = .empty,
    work: []const u8 = ".zig-cache/mutate",
    jobs: usize = 0,
    builds: usize = 0,
    /// In MB. Zero means half of the system memory.
    memory: u64 = 0,
    /// In seconds. Zero means `build_timeout_seconds_default`.
    build_timeout: u64 = 0,
    optimize: []const u8 = "debug",
    zig: []const u8 = "zig",
    /// The `zig build` step that runs the tests, from the config.
    test_step: []const u8 = "test",
    list: bool = false,
    since: ?[]const u8 = null,
    one_per_line: bool = false,
    /// The run fails below this score. 0 sets no limit.
    caught_percent_min: u8 = 0,
    alone: bool = false,
    all_tests: bool = false,
    order: Order = .time,
    exec: bool = false,
};

/// The CPU limit of one test of a mutant is `cpu_floor_us + cpu_factor * baseline`.
/// Each test has its own limit, so a mutant that hangs costs only one of them.
const cpu_floor_us: u64 = 100_000;
const cpu_factor: u64 = 5;
/// The clock limit ends a test that waits and uses no CPU, such as a deadlock.
/// It is `wall_floor_us + 2 * cpu limit + 3 * baseline clock time`.
const wall_floor_us: u64 = 300_000;
/// Marks a work directory. The tool deletes files only in such a directory, and
/// does not copy it with the project.
const marker_name = ".mutate-work";
/// How often the tool reads the memory and the time of a compiler.
const guard_pause_ms: u64 = 20;
/// The memory limit of a test process is `test_memory_factor` times the most
/// memory of its tests with no mutant, and at least `test_memory_floor`.
const test_memory_floor: u64 = 256 << 20;
const test_memory_factor: u64 = 4;
/// The least memory for the compiler of a single mutant.
const build_memory_floor: u64 = 1 << 30;
/// The time limit of a build of the whole project, when nothing gives one. No
/// earlier step gives a time to scale from, and a healthy build takes much less.
const build_timeout_seconds_default: u64 = 600;
/// The build of a single mutant ends after this time plus ten shared builds.
const alone_time_floor_ms: u64 = 60_000;
const output_bytes_max = 64 * 1024 * 1024;
const repair_rounds_max = 20;

const Context = struct {
    gpa: Allocator,
    arena: Allocator,
    io: Io,
    out: *Writer,
    /// The colour mode of `out`.
    color: Io.Terminal.Mode = .no_color,
    options: Options,
    /// Absolute paths.
    tree_dir: []const u8 = "",
    work_dir: []const u8 = "",
    /// Mutants that `--since` or `--one-per-line` leave out.
    deselected: sites.Ids = .empty,
    history: select.History = .{},
    /// The most memory in bytes that the programs may use together.
    memory_max: u64 = 0,
    /// The most memory and the time of the last shared build.
    build_peak: u64 = 0,
    build_ms: u64 = 0,
    /// Builds of single mutants that passed each limit.
    stopped_builds: std.enums.EnumArray(Limit, u32) = .initFill(0),
    /// Mutants that were built one by one.
    built_alone: usize = 0,
};

/// The output of a run, with its colour mode.
fn terminalOf(context: *const Context) Io.Terminal {
    return .{ .writer = context.out, .mode = context.color };
}

/// Writes what a mutant changes, as `before` -> `after`.
fn writeChange(terminal: Io.Terminal, before: []const u8, after: []const u8) !void {
    try style.print(terminal, .failure, "`{s}`", .{before});
    try terminal.writer.writeAll(" -> ");
    try style.print(terminal, .success, "`{s}`", .{after});
}

/// Runs mutation tests with `parsed`, from `parseOptions`. The caller can give a
/// root and modules first.
pub fn run(init: std.process.Init, parsed: Options, color: Io.Terminal.Mode) !u8 {
    const arena = init.arena.allocator();
    var buffer: [4096]u8 = undefined;
    var stdout = Io.File.stdout().writerStreaming(init.io, &buffer);
    var context: Context = .{
        .gpa = init.gpa,
        .arena = arena,
        .io = init.io,
        .out = &stdout.interface,
        .color = color,
        .options = try complete(arena, init.io, parsed),
    };
    defer context.out.flush() catch {}; // The exit code already tells the failure.
    context.memory_max = if (context.options.memory > 0)
        context.options.memory << 20
    else
        (std.process.totalSystemMemory() catch 16 << 30) / 2;

    return mutate(&context);
}

/// Reads the flags, and the settings of `toolsx.zon` under them. `args[0]` is the
/// name of the program.
pub fn parseOptions(arena: Allocator, io: Io, args: []const [:0]const u8, caller: config_file.Caller) !Options {
    const given = try readFlags(arena, args, .{});
    var dir = try Io.Dir.cwd().openDir(io, given.dir, .{});
    defer dir.close(io);
    const config = try config_file.load(arena, io, dir, given.config);
    const settings = config.mutateSettings(caller);

    const since = settings.only_lines_changed_since_git_ref orelse "";
    const percent_min = settings.caught_mutants_percent_min orelse 0;
    if (percent_min > 100) std.process.fatal("caught_mutants_percent_min is {d}, over 100", .{percent_min});

    // The flags apply again on top of the file, so that they override it.
    var start: Options = .{
        .root = config.project.root_source_file orelse "",
        .test_step = config.project.test_step_name,
        .excluded = config.project.excluded_paths,
        .work = settings.work_directory_path,
        .since = if (since.len > 0) since else null,
        .caught_percent_min = percent_min,
        .one_per_line = settings.one_mutant_per_line_max,
        .jobs = settings.parallel_process_count orelse 0,
        .builds = settings.parallel_build_count orelse 0,
        .memory = settings.memory_megabytes_max orelse 0,
        .build_timeout = settings.build_timeout_seconds orelse 0,
        .optimize = @tagName(settings.build_optimize_mode),
    };
    // A `--src` flag replaces the paths of the file, and does not add to them.
    if (given.sources.items.len == 0) try start.sources.appendSlice(arena, settings.source_paths_to_mutate);

    return readFlags(arena, args, start);
}

/// The flags of a user who is in a subdirectory, with their paths from the root of
/// the project. With `--dir`, only that path changes: the others start there.
pub fn rebaseArgs(
    arena: Allocator,
    io: Io,
    /// The directory where the user is, from the root. Empty at the root.
    from: []const u8,
    args: []const [:0]const u8,
) ![]const [:0]const u8 {
    if (from.len == 0) return args;

    var has_dir = false;
    for (args) |arg| has_dir = has_dir or std.mem.eql(u8, arg, "--dir");

    const result = try arena.dupe([:0]const u8, args);
    var flag: []const u8 = "";
    var unused: Options = .{};
    for (result) |*arg| {
        const value_of = flag;
        flag = "";
        if (std.mem.startsWith(u8, arg.*, "--")) {
            if (!parseSwitch(&unused, arg.*)) flag = arg.*;
            continue;
        }
        const wanted = if (has_dir) std.mem.eql(u8, value_of, "--dir") else isPathFlag(value_of);
        if (!wanted) continue;
        const rebased = if (std.mem.eql(u8, value_of, "--module"))
            try project_files.moduleFromStart(arena, io, from, arg.*)
        else
            try rebaseLine(arena, io, from, arg.*);
        arg.* = try arena.dupeSentinel(u8, rebased, 0);
    }

    return result;
}

/// True for the root file, which has no flag, and for each flag with a path.
fn isPathFlag(flag: []const u8) bool {
    for ([_][]const u8{ "", "--config", "--src", "--work", "--module", "--only" }) |name| {
        if (std.mem.eql(u8, flag, name)) return true;
    }

    return false;
}

/// Rebases a path, or the path of a `path:line`.
fn rebaseLine(arena: Allocator, io: Io, from: []const u8, value: []const u8) ![]const u8 {
    const colon = std.mem.findScalarLast(u8, value, ':') orelse value.len;
    const path = try project_files.fromStart(arena, io, from, value[0..colon]);

    return std.mem.concat(arena, u8, &.{ path, value[colon..] });
}

/// The time limit of a build of the whole project.
pub fn buildTimeMax(options: Options) Io.Duration {
    const seconds = if (options.build_timeout > 0) options.build_timeout else build_timeout_seconds_default;

    return .fromSeconds(@intCast(@min(seconds, std.math.maxInt(u32))));
}

/// Sets each option that is still empty.
fn complete(arena: Allocator, io: Io, parsed: Options) !Options {
    var options = parsed;
    if (options.root.len == 0) std.process.fatal("{s}", .{usage});
    if (options.sources.items.len == 0) try addPackageSources(arena, io, &options);
    if (options.sources.items.len == 0) try options.sources.append(arena, "src");
    if (options.jobs == 0) options.jobs = std.Thread.getCpuCount() catch 1;
    // A build uses more than one CPU and much memory.
    if (options.builds == 0) options.builds = @max(1, options.jobs / 2);

    return options;
}

/// Adds the entries of the package's `.paths` that can hold Zig source.
fn addPackageSources(arena: Allocator, io: Io, options: *Options) !void {
    for (options.package_paths.items) |entry| {
        const path = if (entry.len == 0) "." else entry;
        if (std.mem.eql(u8, path, "build.zig")) continue;
        if (!std.mem.endsWith(u8, path, ".zig")) {
            const full = try std.fs.path.join(arena, &.{ options.dir, path });
            const stat = try Io.Dir.cwd().statFile(io, full, .{});
            if (stat.kind != .directory) continue;
        }
        try options.sources.append(arena, path);
    }
}

/// `start` with the flags of `args` on top.
fn readFlags(arena: Allocator, args: []const [:0]const u8, start: Options) !Options {
    var options = start;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (!std.mem.startsWith(u8, arg, "--")) {
            options.root = arg;
        } else if (parseSwitch(&options, arg)) {
            continue;
        } else {
            i += 1;
            if (i == args.len) std.process.fatal("{s} needs a value\n{s}", .{ arg, usage });
            try parseValue(arena, &options, arg, args[i]);
        }
    }

    return options;
}

fn parseSwitch(options: *Options, arg: []const u8) bool {
    const Name = enum { @"--list", @"--all-tests", @"--exec", @"--one-per-line", @"--alone" };

    switch (std.meta.stringToEnum(Name, arg) orelse return false) {
        .@"--list" => options.list = true,
        .@"--all-tests" => options.all_tests = true,
        .@"--exec" => options.exec = true,
        .@"--one-per-line" => options.one_per_line = true,
        .@"--alone" => options.alone = true,
    }

    return true;
}

fn parseValue(arena: Allocator, options: *Options, arg: []const u8, value: []const u8) !void {
    const Name = enum { @"--dir", @"--config", @"--src", @"--package-path", @"--module", @"--work", @"--jobs", @"--builds", @"--memory", @"--build-timeout", @"--optimize", @"--zig", @"--order", @"--since", @"--only" };
    const name = std.meta.stringToEnum(Name, arg) orelse std.process.fatal("unknown option {s}\n{s}", .{ arg, usage });

    switch (name) {
        .@"--dir" => options.dir = value,
        .@"--config" => options.config = value,
        .@"--src" => try options.sources.append(arena, value),
        .@"--package-path" => try options.package_paths.append(arena, value),
        .@"--module" => {
            const cut = std.mem.findScalar(u8, value, '=') orelse std.process.fatal("--module needs name=path", .{});
            try options.modules.append(arena, .{ .name = value[0..cut], .path = value[cut + 1 ..] });
        },
        .@"--work" => options.work = value,
        .@"--jobs" => options.jobs = try std.fmt.parseInt(usize, value, 10),
        .@"--builds" => options.builds = try std.fmt.parseInt(usize, value, 10),
        .@"--memory" => options.memory = try std.fmt.parseInt(u64, value, 10),
        .@"--build-timeout" => options.build_timeout = try std.fmt.parseInt(u64, value, 10),
        .@"--optimize" => options.optimize = value,
        .@"--since" => options.since = value,
        .@"--only" => try options.only.append(arena, value),
        .@"--zig" => options.zig = value,
        .@"--order" => options.order = std.meta.stringToEnum(Order, value) orelse std.process.fatal("{s}", .{usage}),
    }
}

/// One source file that has mutants or can have them.
const Source = struct {
    /// Relative to the project directory.
    path: []const u8,
    text: [:0]const u8,
    generated: sites.Generated = undefined,
    first_id: u32 = 0,
    /// The mutants of the first build, with those that later builds skip.
    all_mutants: []const sites.Mutant = &.{},
};

/// The time that each step took, in milliseconds.
const Times = struct {
    copy: u64 = 0,
    build: u64 = 0,
    baseline: u64 = 0,
    run: u64 = 0,
    alone: u64 = 0,
    build_rounds: u32 = 0,
    /// The single builds went on while the shared binary ran.
    together: bool = false,
};

fn mutate(context: *Context) !u8 {
    var times: Times = .{};
    var clock = Stopwatch.start(context.io);

    try prepare(context);
    const sources = try readSources(context);
    var skipped: sites.Ids = .empty;
    var id_count = try generateAll(context, sources, &skipped);
    for (sources) |*source| source.all_mutants = source.generated.mutants;
    try deselect(context, sources);
    if (context.deselected.count() > 0) {
        var ids = context.deselected.keyIterator();
        while (ids.next()) |id| try skipped.put(context.arena, id.*, {});
        id_count = try generateAll(context, sources, &skipped);
    }
    // Stop before the build when there is nothing to run, as for a change to the documents.
    if (context.deselected.count() == id_count) {
        try style.print(terminalOf(context), .note, "no mutants to run\n", .{});
        return 0;
    }
    context.history = try select.History.load(context.arena, context.io, try workFile(context, "history.tsv"));
    times.copy = clock.lap();

    if (context.options.list) return listMutants(context, sources);

    try build(context, sources, &skipped, &times.build_rounds);
    times.build = clock.lap();

    const tests = try baseline(context, id_count) orelse return 1;
    const reach = try Reach.of(context.arena, tests, id_count);
    times.baseline = clock.lap();

    var results: std.AutoHashMapUnmanaged(u32, Outcome) = .empty;
    var jobs: std.ArrayList(Job) = .empty;
    if (!context.options.alone) try planShared(context, sources, tests, reach, &skipped, &jobs, &results);
    const singles = try listSingles(context, sources, reach, &skipped);
    try runMutants(context, tests, jobs.items, singles, &results, &times);

    try remember(context, sources, tests, results);
    return @intFromBool(!try report(context, sources, tests, results, times));
}

fn deselect(context: *Context, sources: []const Source) !void {
    const options = context.options;
    const changes: ?select.Changes = if (options.since) |ref|
        try select.changedLines(context.arena, context.io, options.dir, ref)
    else
        null;

    for (sources) |source| {
        if (changes) |changed| {
            for (source.all_mutants) |mutant| {
                if (select.isChanged(&changed, source.path, mutant)) continue;
                try context.deselected.put(context.arena, mutant.id, {});
            }
        }
        if (options.only.items.len > 0) {
            for (source.all_mutants) |mutant| {
                if (select.isListed(options.only.items, source.path, mutant)) continue;
                try context.deselected.put(context.arena, mutant.id, {});
            }
        }
        if (options.one_per_line) try select.onePerLine(context.arena, source.all_mutants, &context.deselected);
    }
}

/// Saves the test that caught each mutant, to run it first the next time.
fn remember(
    context: *Context,
    sources: []const Source,
    tests: []const Test,
    outcomes: std.AutoHashMapUnmanaged(u32, Outcome),
) !void {
    for (sources) |source| {
        const keys = try select.keys(context.arena, source.path, source.all_mutants);
        for (source.all_mutants, keys) |mutant, key| {
            const outcome = outcomes.get(mutant.id) orelse continue;
            const index = outcome.caught_by orelse continue;
            try context.history.tests.put(context.arena, key, tests[index].name);
        }
    }

    try context.history.save(context.arena, context.io, try workFile(context, "history.tsv"));
}

const Stopwatch = struct {
    io: Io,
    last: Io.Timestamp,

    fn start(io: Io) Stopwatch {
        return .{ .io = io, .last = Io.Clock.awake.now(io) };
    }

    fn lap(watch: *Stopwatch) u64 {
        const now = Io.Clock.awake.now(watch.io);
        const elapsed = watch.last.durationTo(now);
        watch.last = now;
        return @intCast(@divTrunc(elapsed.toNanoseconds(), std.time.ns_per_ms));
    }
};

/// Makes the work directory, with a copy of the project in `tree`.
fn prepare(context: *Context) !void {
    const io = context.io;
    const cwd = Io.Dir.cwd();
    try cwd.createDirPath(io, context.options.work);
    const work = try cwd.realPathFileAlloc(io, context.options.work, context.arena);
    context.work_dir = work;
    context.tree_dir = try std.fs.path.join(context.arena, &.{ work, "tree" });
    try claimWorkDir(context);
    try copyProject(context, context.tree_dir);
    context.options.root = try buildPath(context, context.options.root);
    for (context.options.modules.items) |*module| module.path = try buildPath(context, module.path);

    const runner_path = try workFile(context, "runner.zig");
    try cwd.writeFile(io, .{ .sub_path = runner_path, .data = runner_source });
    const memory_path = try workFile(context, "memory.zig");
    try cwd.writeFile(io, .{ .sub_path = memory_path, .data = memory_source });
    const inputs_path = try workFile(context, "inputs.zig");
    try cwd.writeFile(io, .{ .sub_path = inputs_path, .data = inputs_source });
}

/// The path of a source file for a build in a copy of the project. A file of the
/// project is in the copy. A file that is not copied, such as one that `build.zig`
/// generates, stays where it is.
fn buildPath(context: *const Context, path: []const u8) ![]const u8 {
    const io = context.io;
    const cwd = Io.Dir.cwd();
    var project = try cwd.openDir(io, context.options.dir, .{});
    defer project.close(io);
    var tree = try cwd.openDir(io, context.tree_dir, .{});
    defer tree.close(io);

    const real = project.realPathFileAlloc(io, path, context.arena) catch {
        std.log.err("the file {s} does not exist", .{path});

        return error.Reported;
    };
    const root = try cwd.realPathFileAlloc(io, context.options.dir, context.arena);
    if (!std.mem.startsWith(u8, real, root) or real.len <= root.len) return real;

    // An absolute path to a file of the project also builds the copy.
    const local = real[root.len + 1 ..];
    tree.access(io, local, .{}) catch return real;

    return local;
}

/// Takes an empty directory, or one that the tool took before. A user's files
/// are never in a directory that the tool deletes from.
fn claimWorkDir(context: *const Context) !void {
    const io = context.io;
    var dir = try Io.Dir.cwd().openDir(io, context.work_dir, .{ .iterate = true });
    defer dir.close(io);

    if (!hasMarker(io, dir)) {
        var entries = dir.iterate();
        if (try entries.next(io) != null) {
            const message = "the work directory {s} has files that this tool did not make. Give an empty directory.";
            std.log.err(message, .{context.work_dir});

            return error.Reported;
        }
    }
    try dir.writeFile(io, .{
        .sub_path = marker_name,
        .data = "The mutate tool made this directory, and deletes files in it.\n",
    });
}

fn hasMarker(io: Io, dir: Io.Dir) bool {
    dir.access(io, marker_name, .{}) catch return false;
    return true;
}

/// Makes `path` a new copy of the project.
fn copyProject(context: *const Context, path: []const u8) !void {
    const io = context.io;
    const cwd = Io.Dir.cwd();
    try cwd.deleteTree(io, path);
    try cwd.createDirPath(io, path);

    var from = try cwd.openDir(io, context.options.dir, .{ .iterate = true });
    defer from.close(io);
    var to = try cwd.openDir(io, path, .{});
    defer to.close(io);
    try copyDir(context, from, to);
}

/// Copies the project, without caches and version control.
fn copyDir(context: *const Context, from: Io.Dir, to: Io.Dir) !void {
    const io = context.io;
    var entries = from.iterate();

    while (try entries.next(io)) |entry| {
        if (isSkippedName(entry.name)) continue;

        if (entry.kind == .directory) {
            var child_from = try from.openDir(io, entry.name, .{ .iterate = true });
            defer child_from.close(io);
            // A work directory holds a copy of the project. A copy of that has no end.
            if (hasMarker(io, child_from)) continue;
            try to.createDirPath(io, entry.name);
            var child_to = try to.openDir(io, entry.name, .{});
            defer child_to.close(io);
            try copyDir(context, child_from, child_to);
        } else if (entry.kind == .file) {
            try from.copyFile(entry.name, to, entry.name, io, .{});
        }
    }
}

fn isSkippedName(name: []const u8) bool {
    for ([_][]const u8{ ".zig-cache", "zig-out", "zig-pkg", ".git", ".jj" }) |skipped| {
        if (std.mem.eql(u8, name, skipped)) return true;
    }

    return false;
}

/// False for test code: a change there does not test the tests.
fn isMutable(io: Io, root: Io.Dir, path: []const u8) bool {
    if (!std.mem.endsWith(u8, path, ".zig")) return false;
    if (project_files.isInTestsDirectory(io, root, path)) return false;
    var parts = std.mem.splitAny(u8, path, "/\\");
    while (parts.next()) |part| {
        if (std.mem.eql(u8, part, "test")) return false;
    }
    const name = std.fs.path.basename(path);

    return !std.mem.endsWith(u8, name, "_test.zig") and !std.mem.endsWith(u8, name, "_tests.zig") and
        !std.mem.eql(u8, name, "build.zig");
}

/// The files of `--src`, sorted, so that mutant IDs are the same on each run.
fn readSources(context: *Context) ![]Source {
    const io = context.io;
    const arena = context.arena;
    var tree = try Io.Dir.cwd().openDir(io, context.tree_dir, .{});
    defer tree.close(io);
    var paths: std.ArrayList([]const u8) = .empty;

    for (context.options.sources.items) |source_path| {
        if (std.mem.endsWith(u8, source_path, ".zig")) {
            if (!project_files.isExcluded(source_path, context.options.excluded)) try paths.append(arena, source_path);
            continue;
        }
        var dir = try tree.openDir(io, source_path, .{ .iterate = true });
        defer dir.close(io);
        var walker = try dir.walk(arena);
        defer walker.deinit();
        while (try walker.next(io)) |entry| {
            if (entry.kind != .file or !isMutable(io, dir, entry.path)) continue;
            const path = try std.fs.path.join(arena, &.{ source_path, entry.path });
            if (!project_files.isExcluded(path, context.options.excluded)) try paths.append(arena, path);
        }
    }
    std.mem.sort([]const u8, paths.items, {}, isBefore);

    const sources = try arena.alloc(Source, paths.items.len);
    for (sources, paths.items) |*source, path| {
        const text = try tree.readFileAllocOptions(io, path, arena, .limited(16 << 20), .of(u8), 0);
        source.* = .{ .path = path, .text = text };
    }

    return sources;
}

fn isBefore(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}

/// Writes the mutated copies. Returns the largest mutant ID.
fn generateAll(context: *Context, sources: []Source, skipped: *const sites.Ids) !u32 {
    var tree = try Io.Dir.cwd().openDir(context.io, context.tree_dir, .{});
    defer tree.close(context.io);
    var next_id: u32 = 1;

    for (sources) |*source| {
        source.first_id = next_id;
        source.generated = sites.generate(context.arena, source.text, next_id, skipped) catch |err| {
            std.log.err("{s}: {t}", .{ source.path, err });

            return error.Reported;
        };
        next_id += source.generated.id_count;
        try tree.writeFile(context.io, .{ .sub_path = source.path, .data = source.generated.source });
    }

    return next_id - 1;
}

fn binaryPath(context: *const Context) ![]const u8 {
    return std.fs.path.join(context.arena, &.{ context.work_dir, "test_bin" });
}

/// The command that builds the test binary.
fn buildArgs(context: *const Context, binary: []const u8) ![]const []const u8 {
    const arena = context.arena;
    const options = context.options;
    var argv: std.ArrayList([]const u8) = .empty;
    // The full reference trace shows which mutated line caused an error in `std`.
    try argv.appendSlice(arena, &.{ options.zig, "test", "--test-no-exec", "-lc", "-freference-trace=64" });
    // The tool reads the errors, so `zig` must not colour them.
    try argv.appendSlice(arena, &.{ "--color", "off" });
    try argv.appendSlice(arena, &.{ "-fno-ubsan-rt", "--test-runner" });
    try argv.append(arena, try std.fs.path.join(arena, &.{ context.work_dir, "runner.zig" }));
    try argv.append(arena, try std.fmt.allocPrint(arena, "-femit-bin={s}", .{binary}));

    for (options.modules.items) |module| try argv.appendSlice(arena, &.{ "--dep", module.name });
    try appendModule(context, &argv, "root", options.root);
    for (options.modules.items) |module| try appendModule(context, &argv, module.name, module.path);

    return argv.items;
}

/// Each flag makes the build faster. None changes what safe Zig code does. A mutant
/// prints no trace, and the build compiles no C code.
const module_flags = [_][]const u8{ "-fstrip", "-fno-unwind-tables", "-fno-stack-protector", "-fno-sanitize-c" };

fn appendModule(context: *const Context, argv: *std.ArrayList([]const u8), name: []const u8, path: []const u8) !void {
    const arena = context.arena;
    try argv.appendSlice(arena, &.{ "-O", context.options.optimize });
    try argv.appendSlice(arena, &module_flags);
    try argv.append(arena, try std.fmt.allocPrint(arena, "-M{s}={s}", .{ name, path }));
}

fn runIn(context: *const Context, dir: []const u8, argv: []const []const u8) !std.process.RunResult {
    return std.process.run(context.gpa, context.io, .{
        .argv = argv,
        .cwd = .{ .path = dir },
        .stdout_limit = .limited(output_bytes_max),
        .stderr_limit = .limited(output_bytes_max),
    });
}

fn succeeded(term: std.process.Child.Term) bool {
    return term == .exited and term.exited == 0;
}

/// What a compiler run can use.
pub const Limits = struct { memory_max: u64, time_max_ms: u64 };

/// The limit that a compiler run passed.
pub const Limit = enum { memory, time };

/// Watches a compiler process, and ends it when it passes a limit.
const Guard = struct {
    pid: std.posix.pid_t,
    limits: Limits,
    peak: u64 = 0,
    stopped: ?Limit = null,

    fn watch(guard: *Guard, io: Io) void {
        const started = Io.Clock.awake.now(io);
        var passed = guard.passedLimit(io, started);
        while (passed == null) : (passed = guard.passedLimit(io, started)) {
            // The caller cancels this task when the compiler ends.
            io.sleep(.fromMilliseconds(guard_pause_ms), .awake) catch return;
        }

        guard.stopped = passed;
        std.posix.kill(guard.pid, .KILL) catch {}; // It ended by itself in the meantime.
    }

    /// The limit that the compiler has passed now, if any. It also records the
    /// most memory.
    fn passedLimit(guard: *Guard, io: Io, started: Io.Timestamp) ?Limit {
        const used = memory.footprint(guard.pid);
        guard.peak = @max(guard.peak, used);
        if (used > guard.limits.memory_max) return .memory;
        const elapsed = started.durationTo(Io.Clock.awake.now(io));
        if (elapsed.toMilliseconds() >= guard.limits.time_max_ms) return .time;

        return null;
    }
};

/// The end of a compiler run.
pub const Compiled = struct {
    term: std.process.Child.Term,
    peak: u64,
    /// Null when the run passed no limit.
    stopped: ?Limit,
};

/// Runs the compiler in `dir`, with its errors in the file `log`.
pub fn compile(
    io: Io,
    dir: []const u8,
    argv: []const []const u8,
    log: []const u8,
    limits: Limits,
) !Compiled {
    var errors = try Io.Dir.cwd().createFile(io, log, .{});
    defer errors.close(io);
    var child = try std.process.spawn(io, .{
        .argv = argv,
        .cwd = .{ .path = dir },
        .stdin = .ignore,
        .stdout = .ignore,
        .stderr = .{ .file = errors },
    });
    errdefer child.kill(io);

    var guard: Guard = .{ .pid = child.id.?, .limits = limits };
    var watcher = try io.concurrent(Guard.watch, .{ &guard, io });
    defer watcher.cancel(io);
    const term = try child.wait(io);
    watcher.cancel(io);

    return .{ .term = term, .peak = guard.peak, .stopped = guard.stopped };
}

/// Builds the test binary. A mutant that does not compile is removed, and the
/// build runs again.
fn build(context: *Context, sources: []Source, skipped: *sites.Ids, rounds: *u32) !void {
    const argv = try buildArgs(context, try binaryPath(context));
    const time_max = buildTimeMax(context.options);
    const limits: Limits = .{ .memory_max = context.memory_max, .time_max_ms = @intCast(time_max.toMilliseconds()) };

    while (rounds.* < repair_rounds_max) {
        rounds.* += 1;
        const name = try std.fmt.allocPrint(context.arena, "build-{d}.log", .{rounds.*});
        const started = Stopwatch.start(context.io);
        const result = try compile(context.io, context.tree_dir, argv, try workFile(context, name), limits);
        if (result.stopped) |passed| return reportStopped(passed, limits);
        var watch = started;
        context.build_ms = watch.lap();
        context.build_peak = result.peak;
        if (succeeded(result.term)) return;

        const errors = try readWork(context, name);
        const before = skipped.count();
        try skipFailed(context, sources, errors, skipped);
        if (skipped.count() == before) {
            std.log.err("the build fails, and no mutant is the cause:\n{s}", .{errors});

            return error.Reported;
        }
        _ = try generateAll(context, sources, skipped);
    }

    std.log.err("the build still fails after {d} repairs", .{repair_rounds_max});

    return error.Reported;
}

/// Writes why the shared build was stopped.
fn reportStopped(passed: Limit, limits: Limits) error{Reported} {
    switch (passed) {
        .memory => {
            const message = "the compiler used more than {d} MB and was stopped. Set a higher --memory.";
            std.log.err(message, .{limits.memory_max >> 20});
        },
        .time => {
            const message = "the compiler ran for more than {d} s and was stopped. Set a higher --build-timeout.";
            std.log.err(message, .{limits.time_max_ms / std.time.ms_per_s});
        },
    }

    return error.Reported;
}

const Location = struct { source: usize, line: u32 };

/// The first `path:line:column:` of a mutated file on this line of compiler output.
fn findLocation(sources: []const Source, line: []const u8) ?Location {
    for (sources, 0..) |source, i| {
        const at = std.mem.find(u8, line, source.path) orelse continue;
        var rest = line[at + source.path.len ..];
        if (rest.len == 0 or rest[0] != ':') continue;
        rest = rest[1..];
        const colon = std.mem.findScalar(u8, rest, ':') orelse continue;
        const number = std.fmt.parseInt(u32, rest[0..colon], 10) catch continue;
        return .{ .source = i, .line = number };
    }

    return null;
}

/// Skips the mutants at `location`. Returns false when there is none.
fn skipAt(context: *const Context, sources: []const Source, location: Location, skipped: *sites.Ids) !bool {
    const generated = sources[location.source].generated;

    if (generated.helper_line > 0 and location.line >= generated.helper_line) {
        const index = location.line - generated.helper_line;
        if (index >= generated.helper_ids.len) return false;
        const entry = try skipped.getOrPut(context.arena, generated.helper_ids[index]);
        return !entry.found_existing;
    }

    var found = false;
    for (generated.mutants) |mutant| {
        if (location.line < mutant.line or location.line > mutant.line_last) continue;
        const entry = try skipped.getOrPut(context.arena, mutant.id);
        found = found or !entry.found_existing;
    }

    return found;
}

/// When no mutant is on the line, skips the mutants of the function that holds it.
fn skipFunction(context: *const Context, sources: []const Source, location: Location, skipped: *sites.Ids) !bool {
    const generated = sources[location.source].generated;
    var best: ?sites.Lines = null;
    for (generated.functions) |function| {
        if (location.line < function.first or location.line > function.last) continue;
        if (best == null or function.first > best.?.first) best = function;
    }
    const function = best orelse return false;

    var found = false;
    for (generated.mutants) |mutant| {
        if (mutant.line < function.first or mutant.line > function.last) continue;
        const entry = try skipped.getOrPut(context.arena, mutant.id);
        found = found or !entry.found_existing;
    }

    return found;
}

/// For each error, skips the mutants of the first line of its trace that has one.
/// If no line has one, skips the mutants of the first function of its trace.
fn skipFailed(context: *const Context, sources: []const Source, stderr: []const u8, skipped: *sites.Ids) !void {
    var start = errorStart(stderr, 0);

    while (start < stderr.len) {
        const next = errorStart(stderr, start + 1);
        const block = stderr[start..next];
        if (!try skipBlock(context, sources, block, skipped, skipAt)) {
            _ = try skipBlock(context, sources, block, skipped, skipFunction);
        }
        start = next;
    }
}

/// The start of the next line, from `from`, that reports an error.
fn errorStart(stderr: []const u8, from: usize) usize {
    var position = from;
    if (position > 0) position = (std.mem.findScalarPos(u8, stderr, from, '\n') orelse return stderr.len) + 1;

    while (position < stderr.len) {
        const end = std.mem.findScalarPos(u8, stderr, position, '\n') orelse stderr.len;
        if (std.mem.find(u8, stderr[position..end], ": error: ") != null) return position;
        position = end + 1;
    }

    return stderr.len;
}

fn skipBlock(
    context: *const Context,
    sources: []const Source,
    block: []const u8,
    skipped: *sites.Ids,
    comptime skip: fn (*const Context, []const Source, Location, *sites.Ids) Allocator.Error!bool,
) !bool {
    var lines = std.mem.splitScalar(u8, block, '\n');
    while (lines.next()) |line| {
        const location = findLocation(sources, line) orelse continue;
        if (try skip(context, sources, location, skipped)) return true;
    }

    return false;
}

/// `invalid`: the mutant does not compile.
const Status = enum { passed, failed, crashed, timeout, memory, not_reached, invalid };

const Test = struct {
    name: []const u8,
    cpu_us: u64,
    wall_us: u64,
    /// The most memory that it had resident, in bytes.
    memory: u64,
    /// The IDs of the mutants that the test reaches.
    hits: std.DynamicBitSetUnmanaged,
    /// Those that give a value that differs from the original. A test cannot
    /// catch one that never does.
    differs: std.DynamicBitSetUnmanaged,
};

fn runBinary(
    context: *const Context,
    dir: []const u8,
    binary: []const u8,
    arguments: []const []const u8,
) !void {
    var argv: std.ArrayList([]const u8) = .empty;
    try argv.append(context.arena, binary);
    try argv.appendSlice(context.arena, arguments);

    const result = try runIn(context, dir, argv.items);
    defer context.gpa.free(result.stdout);
    defer context.gpa.free(result.stderr);
    if (succeeded(result.term)) return;

    // An error, not an exit, so that the builds that run at the same time stop.
    std.log.err("the test binary failed:\n{s}", .{result.stderr});
    return error.TestBinaryFailed;
}

fn workFile(context: *const Context, name: []const u8) ![]const u8 {
    return std.fs.path.join(context.arena, &.{ context.work_dir, name });
}

fn readWork(context: *const Context, name: []const u8) ![]const u8 {
    const path = try workFile(context, name);
    return Io.Dir.cwd().readFileAlloc(context.io, path, context.arena, .limited(output_bytes_max));
}

/// Runs each test alone, with no mutant. Returns null when a test fails.
fn baseline(context: *Context, id_count: u32) !?[]Test {
    var failures: []const []const u8 = &.{};

    // Tests that share a file or a port can fail only in parallel, so a run that
    // fails gets one more turn with one job.
    var next_jobs: ?usize = context.options.jobs;
    while (next_jobs) |jobs| : (next_jobs = if (jobs > 1) 1 else null) {
        const path = try workFile(context, "baseline.txt");
        const count_text = try std.fmt.allocPrint(context.arena, "{d}", .{id_count + 1});
        // Each process gets an equal part of the memory.
        const limit = @max(test_memory_floor, context.memory_max / jobs);
        const parallel = @min(jobs, parallelFor(context, limit, context.memory_max));
        const jobs_text = try std.fmt.allocPrint(context.arena, "{d}", .{parallel});
        const limit_text = try std.fmt.allocPrint(context.arena, "{d}", .{limit});
        const record = [_][]const u8{ "record", path, count_text, jobs_text, limit_text };
        try runBinary(context, context.tree_dir, try binaryPath(context), &record);

        const tests, failures = try parseBaseline(context, try readWork(context, "baseline.txt"), id_count);
        if (failures.len == 0) {
            if (jobs < context.options.jobs) {
                // The mutant runs must not run these tests at the same time either.
                context.options.jobs = 1;
                context.options.builds = 1;
                const why = "Some tests fail when they run at the same time. The tool runs one at a time.\n";
                try style.print(terminalOf(context), .warning, why, .{});
            }
            return tests;
        }
    }

    const what = "These tests fail with no mutant. Each test runs alone, in its own process.\n";
    try style.print(terminalOf(context), .failure, what, .{});
    for (failures) |name| try context.out.print("  {s}\n", .{name});

    return null;
}

fn parseBaseline(context: *const Context, data: []const u8, id_count: u32) !struct { []Test, []const []const u8 } {
    const arena = context.arena;
    var tests: std.ArrayList(Test) = .empty;
    var failures: std.ArrayList([]const u8) = .empty;
    var lines = std.mem.tokenizeScalar(u8, data, '\n');

    while (lines.next()) |line| {
        const tab = std.mem.findScalar(u8, line, '\t') orelse return error.BadBaseline;
        var fields = std.mem.tokenizeScalar(u8, line[0..tab], ' ');
        const index = try std.fmt.parseInt(usize, fields.next() orelse return error.BadBaseline, 10);
        const status = fields.next() orelse return error.BadBaseline;
        const cpu_us = try std.fmt.parseInt(u64, fields.next() orelse return error.BadBaseline, 10);
        const wall_us = try std.fmt.parseInt(u64, fields.next() orelse return error.BadBaseline, 10);
        const peak = try std.fmt.parseInt(u64, fields.next() orelse return error.BadBaseline, 10);

        var hits: std.DynamicBitSetUnmanaged = try .initEmpty(arena, id_count + 1);
        var differs: std.DynamicBitSetUnmanaged = try .initEmpty(arena, id_count + 1);
        // A run of IDs: `first` or `first:last`, with a `-` when no value differs.
        while (fields.next()) |field| {
            const same_value = field[0] == '-';
            var ends = std.mem.splitScalar(u8, field[@intFromBool(same_value)..], ':');
            const first = try std.fmt.parseInt(u32, ends.first(), 10);
            const last = if (ends.next()) |text| try std.fmt.parseInt(u32, text, 10) else first;
            const range: std.bit_set.Range = .{ .start = first, .end = last + 1 };
            hits.setRangeValue(range, true);
            if (!same_value) differs.setRangeValue(range, true);
        }

        const name = line[tab + 1 ..];
        if (!std.mem.eql(u8, status, "passed")) try failures.append(arena, name);
        while (tests.items.len <= index) try tests.append(arena, undefined);
        tests.items[index] = .{
            .name = name,
            .cpu_us = cpu_us,
            .wall_us = wall_us,
            .memory = peak,
            .hits = hits,
            .differs = differs,
        };
    }

    return .{ tests.items, failures.items };
}

/// What happened to one mutant.
const Outcome = struct {
    status: Status,
    /// The test that caught it.
    caught_by: ?u32 = null,
    /// No test reaches it with a value that differs from the original.
    same_value: bool = false,
};

const Job = struct {
    id: u32,
    tests: []const u32,
    /// The CPU time of the tests with no mutant.
    estimate_us: u64,
    /// The most memory of one of the tests with no mutant.
    memory: u64,

    fn isLonger(_: void, a: Job, b: Job) bool {
        return a.estimate_us > b.estimate_us;
    }
};

const TestOrder = struct {
    tests: []const Test,
    by: Order,

    fn isBefore(order: TestOrder, a: u32, b: u32) bool {
        if (order.by == .file) return a < b;
        return order.tests[a].cpu_us < order.tests[b].cpu_us;
    }
};

/// The tests of each mutant ID, and the IDs that a test reaches. One pass over the
/// marks of the tests makes them. A search of all tests for each mutant takes much
/// time in a large project.
const Reach = struct {
    /// The tests that give a different value for the ID, in test order.
    catchers: []const std.ArrayList(u32),
    reached: std.DynamicBitSetUnmanaged,

    fn of(arena: Allocator, tests: []const Test, id_count: u32) !Reach {
        const catchers = try arena.alloc(std.ArrayList(u32), id_count + 1);
        @memset(catchers, .empty);
        var reached: std.DynamicBitSetUnmanaged = try .initEmpty(arena, id_count + 1);

        for (tests, 0..) |one_test, i| {
            reached.setUnion(one_test.hits);
            var ids = one_test.differs.iterator(.{});
            while (ids.next()) |id| try catchers[id].append(arena, @intCast(i));
        }

        return .{ .catchers = catchers, .reached = reached };
    }
};

fn planJob(context: *const Context, tests: []const Test, reach: Reach, id: u32, killer: ?[]const u8) !Job {
    const selected = if (context.options.all_tests)
        try allTests(context.arena, tests.len)
    else
        reach.catchers[id].items;

    return makeJob(context, tests, selected, id, killer);
}

fn allTests(arena: Allocator, count: usize) ![]u32 {
    const all = try arena.alloc(u32, count);
    for (all, 0..) |*test_index, i| test_index.* = @intCast(i);

    return all;
}

/// The job of one mutant, with the quickest test first. The test that caught it last
/// time goes before all of them. It sorts `selected` in place.
fn makeJob(context: *const Context, tests: []const Test, selected: []u32, id: u32, killer: ?[]const u8) Job {
    var estimate_us: u64 = 0;
    var memory_peak: u64 = 0;
    for (selected) |test_index| {
        estimate_us += tests[test_index].cpu_us;
        memory_peak = @max(memory_peak, tests[test_index].memory);
    }
    const order: TestOrder = .{ .tests = tests, .by = context.options.order };
    std.mem.sort(u32, selected, order, TestOrder.isBefore);
    if (killer) |name| {
        for (selected, 0..) |test_index, i| {
            if (!std.mem.eql(u8, tests[test_index].name, name)) continue;
            std.mem.rotate(u32, selected[0 .. i + 1], i);
            break;
        }
    }

    return .{
        .id = id,
        .tests = selected,
        .estimate_us = estimate_us,
        .memory = memory_peak,
    };
}

/// How many processes of `limit` bytes can run at the same time in `memory_max` bytes.
fn parallelFor(context: *const Context, limit: u64, memory_max: u64) usize {
    const fits: usize = @intCast(@max(1, memory_max / @max(limit, 1)));

    return @min(context.options.jobs, fits);
}

/// The memory limit of each test process of a job.
fn testLimit(job: Job, memory_cap: u64) u64 {
    return @min(memory_cap, @max(test_memory_floor, test_memory_factor * job.memory));
}

/// The longest jobs go first, so that no long job starts near the end. Returns
/// the largest memory limit of a job.
fn writePlan(context: *const Context, tests: []const Test, jobs: []Job, name: []const u8, memory_cap: u64) !u64 {
    std.mem.sort(Job, jobs, {}, Job.isLonger);

    var plan: Writer.Allocating = .init(context.arena);
    // The limits of a test are the same for each mutant, so line 1 has them once.
    for (tests) |one_test| {
        const cpu_us = cpu_floor_us + cpu_factor * one_test.cpu_us;
        const wall_us = wall_floor_us + 2 * cpu_us + 3 * one_test.wall_us;
        try plan.writer.print("{d}/{d} ", .{ cpu_us, wall_us });
    }
    try plan.writer.writeByte('\n');

    var largest: u64 = 0;
    for (jobs) |job| {
        const limit = testLimit(job, memory_cap);
        largest = @max(largest, limit);
        try plan.writer.print("{d} {d}", .{ job.id, limit });
        for (job.tests) |test_index| try plan.writer.print(" {d}", .{test_index});
        try plan.writer.writeByte('\n');
    }

    const path = try workFile(context, name);
    try Io.Dir.cwd().writeFile(context.io, .{ .sub_path = path, .data = plan.written() });

    return largest;
}

/// Adds a job for each mutant of the shared build that a test can catch. The others
/// get their outcome here.
fn planShared(
    context: *const Context,
    sources: []const Source,
    tests: []const Test,
    reach: Reach,
    skipped: *const sites.Ids,
    jobs: *std.ArrayList(Job),
    outcomes: *std.AutoHashMapUnmanaged(u32, Outcome),
) !void {
    for (sources) |source| {
        const keys = try select.keys(context.arena, source.path, source.all_mutants);
        for (source.all_mutants, keys) |mutant, key| {
            if (skipped.contains(mutant.id)) continue;
            const job = try planJob(context, tests, reach, mutant.id, context.history.tests.get(key));
            if (job.tests.len > 0) {
                try jobs.append(context.arena, job);
            } else if (reach.reached.isSet(mutant.id)) {
                // It survives, and no run is necessary to know that.
                try outcomes.put(context.arena, mutant.id, .{ .status = .passed, .same_value = true });
            } else try outcomes.put(context.arena, mutant.id, .{ .status = .not_reached });
        }
    }
}

/// Runs the shared binary for `jobs`, and builds each of `singles`. Both go on at the
/// same time when the builds leave at least half of the memory for the tests.
fn runMutants(
    context: *Context,
    tests: []const Test,
    jobs: []Job,
    singles: []Single,
    outcomes: *std.AutoHashMapUnmanaged(u32, Outcome),
    times: *Times,
) !void {
    // Each build gets an equal part of the memory, and enough for one build.
    const need = @max(build_memory_floor, 2 * context.build_peak);
    const fits: usize = @intCast(@max(1, context.memory_max / need));
    const builds = @min(singles.len, context.options.builds, fits);
    const reserve = builds * need;
    // Both run at the same time only when the tests keep their memory limit and all
    // their processes. With one job, tests must not run at the same time.
    var largest: u64 = 0;
    for (jobs) |job| largest = @max(largest, testLimit(job, context.memory_max));
    const rest = context.memory_max -| reserve;
    times.together = jobs.len > 0 and builds > 0 and context.options.jobs > 1 and largest <= rest and
        parallelFor(context, largest, rest) == parallelFor(context, largest, context.memory_max);

    var clock = Stopwatch.start(context.io);
    if (times.together) {
        var single_builds = try context.io.concurrent(runSingles, .{ context, tests, singles, builds, need });
        defer _ = single_builds.cancel(context.io) catch 0;
        try runShared(context, tests, jobs, rest, outcomes);
        times.run = clock.lap();
        times.alone = try single_builds.await(context.io);
    } else {
        if (jobs.len > 0) try runShared(context, tests, jobs, context.memory_max, outcomes);
        times.run = clock.lap();
        if (builds > 0) times.alone = try runSingles(context, tests, singles, builds, context.memory_max / builds);
    }

    for (singles) |single| {
        if (single.failure) |failure| return failure;
        try outcomes.put(context.arena, single.id, single.outcome);
    }
}

/// Runs `jobs` with the shared binary, in at most `memory_max` bytes.
fn runShared(
    context: *const Context,
    tests: []const Test,
    jobs: []Job,
    memory_max: u64,
    outcomes: *std.AutoHashMapUnmanaged(u32, Outcome),
) !void {
    const largest = try writePlan(context, tests, jobs, "plan.txt", memory_max);
    const parallel = parallelFor(context, largest, memory_max);
    try runPlan(context, context.tree_dir, try binaryPath(context), "plan.txt", outcomes, tests.len, null, parallel);
}

/// Runs `plan.txt` with `binary`. `id` names the mutant when the plan uses mutant 0.
fn runPlan(
    context: *const Context,
    dir: []const u8,
    binary: []const u8,
    plan: []const u8,
    outcomes: *std.AutoHashMapUnmanaged(u32, Outcome),
    test_count: usize,
    id: ?u32,
    parallel: usize,
) !void {
    const mode = if (context.options.exec) "exec" else "run";
    const jobs_text = try std.fmt.allocPrint(context.arena, "{d}", .{parallel});
    const out_name = try std.fmt.allocPrint(context.arena, "out-{s}", .{plan});
    const arguments = [_][]const u8{ mode, try workFile(context, plan), try workFile(context, out_name), jobs_text };
    try runBinary(context, dir, binary, &arguments);

    var lines = std.mem.tokenizeScalar(u8, try readWork(context, out_name), '\n');
    while (lines.next()) |line| {
        var fields = std.mem.tokenizeScalar(u8, line, ' ');
        const planned = try std.fmt.parseInt(u32, fields.next() orelse return error.BadRun, 10);
        const status = std.meta.stringToEnum(Status, fields.next() orelse "") orelse return error.BadRun;
        const test_index = try std.fmt.parseInt(u32, fields.next() orelse return error.BadRun, 10);
        const caught_by: ?u32 = if (status == .passed or test_index >= test_count) null else test_index;
        try outcomes.put(context.arena, id orelse planned, .{ .status = status, .caught_by = caught_by });
    }
}

/// A mutant that is built by itself, for those that do not compile in the shared
/// build, and for `--alone`.
const Single = struct {
    source: *const Source,
    id: u32,
    outcome: Outcome = .{ .status = .invalid },
    /// Why the tool could not build or run it.
    failure: ?anyerror = null,
};

/// A copy of the project in which one worker builds its mutants.
const Worker = struct {
    dir: []const u8,
    binary: []const u8,
    /// The name of its run plan: all tests, quickest first.
    plan: []const u8,
    /// The compiler writes its errors here.
    log: []const u8,
    build_argv: []const []const u8,
    limits: Limits,
};

const Queue = struct {
    context: *const Context,
    test_count: usize,
    singles: []Single,
    /// The next mutant that no worker has taken.
    next: std.atomic.Value(usize) = .init(0),
    /// Builds that passed each limit.
    stopped_memory: std.atomic.Value(u32) = .init(0),
    stopped_time: std.atomic.Value(u32) = .init(0),

    /// The next mutant, for one worker only. Null when all are taken.
    fn take(queue: *Queue) ?*Single {
        const index = queue.next.fetchAdd(1, .monotonic);
        if (index >= queue.singles.len) return null;

        return &queue.singles[index];
    }
};

/// The mutants that need a build of their own. With `--alone`, these are all of them.
/// Else they are those that do not compile in the shared build, and the constants that
/// no test reaches.
fn listSingles(
    context: *Context,
    sources: []const Source,
    reach: Reach,
    skipped: *const sites.Ids,
) ![]Single {
    var singles: std.ArrayList(Single) = .empty;
    for (sources) |*source| {
        for (0..source.generated.id_count) |offset| {
            const id = source.first_id + @as(u32, @intCast(offset));
            if (context.deselected.contains(id)) continue;
            if (!context.options.alone and !skipped.contains(id)) continue;
            try singles.append(context.arena, .{ .source = source, .id = id });
        }
        if (context.options.alone) continue;
        // The shared build cannot change arithmetic that the compiler calculates,
        // and then no test records that it reaches the mutant. These results replace
        // those of the shared build.
        for (source.generated.mutants) |mutant| {
            if (!mutant.constant or reach.reached.isSet(mutant.id)) continue;
            try singles.append(context.arena, .{ .source = source, .id = mutant.id });
        }
    }
    context.built_alone = singles.items.len;

    return singles.items;
}

/// Builds and runs each of `singles` with all tests, `count` at the same time, with
/// `memory_max` bytes for each. Returns the time in milliseconds.
fn runSingles(context: *Context, tests: []const Test, singles: []Single, count: usize, memory_max: u64) !u64 {
    var clock = Stopwatch.start(context.io);
    const limits: Limits = .{
        .memory_max = memory_max,
        .time_max_ms = alone_time_floor_ms + 10 * context.build_ms,
    };
    const workers = try context.arena.alloc(Worker, count);
    for (workers, 0..) |*worker, number| worker.* = try makeWorker(context, tests, number, limits);

    var queue: Queue = .{ .context = context, .test_count = tests.len, .singles = singles };
    var group: Io.Group = .init;
    defer group.cancel(context.io);
    for (workers) |worker| try group.concurrent(context.io, buildSingles, .{ &queue, worker });
    try group.await(context.io);
    context.stopped_builds.set(.memory, queue.stopped_memory.load(.monotonic));
    context.stopped_builds.set(.time, queue.stopped_time.load(.monotonic));

    return clock.lap();
}

fn makeWorker(context: *const Context, tests: []const Test, number: usize, limits: Limits) !Worker {
    const arena = context.arena;
    const dir = try workFile(context, try std.fmt.allocPrint(arena, "alone-{d}", .{number}));
    try copyProject(context, dir);
    const binary = try workFile(context, try std.fmt.allocPrint(arena, "alone_bin-{d}", .{number}));
    const plan = try std.fmt.allocPrint(arena, "plan-alone-{d}.txt", .{number});
    try writeAllTestsPlan(context, tests, plan, limits.memory_max);

    return .{
        .dir = dir,
        .binary = binary,
        .plan = plan,
        .log = try workFile(context, try std.fmt.allocPrint(arena, "alone-{d}.log", .{number})),
        .build_argv = try buildArgs(context, binary),
        .limits = limits,
    };
}

fn buildSingles(queue: *Queue, worker: Worker) void {
    while (queue.take()) |single| {
        single.outcome = runSingle(queue, worker, single.*) catch |failure| {
            single.failure = failure;
            continue;
        };
    }
}

fn runSingle(queue: *Queue, worker: Worker, single: Single) !Outcome {
    const context = queue.context;
    const source = single.source;
    var dir = try Io.Dir.cwd().openDir(context.io, worker.dir, .{});
    defer dir.close(context.io);

    const changed = try sites.applyAlone(context.arena, source.text, source.first_id, single.id);
    try dir.writeFile(context.io, .{ .sub_path = source.path, .data = changed });
    const result = try compile(context.io, worker.dir, worker.build_argv, worker.log, worker.limits);
    try dir.writeFile(context.io, .{ .sub_path = source.path, .data = source.text });
    if (result.stopped) |passed| {
        const counter = switch (passed) {
            .memory => &queue.stopped_memory,
            .time => &queue.stopped_time,
        };
        _ = counter.fetchAdd(1, .monotonic);
    }
    if (result.stopped != null or !succeeded(result.term)) return .{ .status = .invalid };

    var outcomes: std.AutoHashMapUnmanaged(u32, Outcome) = .empty;
    try runPlan(context, worker.dir, worker.binary, worker.plan, &outcomes, queue.test_count, single.id, 1);

    return outcomes.get(single.id) orelse error.BadRun;
}

/// One job: mutant 0, all tests, quickest first.
fn writeAllTestsPlan(context: *const Context, tests: []const Test, name: []const u8, memory_cap: u64) !void {
    var jobs = [_]Job{makeJob(context, tests, try allTests(context.arena, tests.len), 0, null)};
    _ = try writePlan(context, tests, &jobs, name, memory_cap);
}

fn listMutants(context: *Context, sources: []const Source) !u8 {
    var count: usize = 0;
    for (sources) |source| {
        for (source.generated.mutants) |mutant| {
            const terminal = terminalOf(context);
            try style.print(terminal, .place, "{s}:{d}:{d}:", .{ source.path, mutant.line, mutant.column });
            try context.out.print(" {t} ", .{mutant.kind});
            try writeChange(terminal, mutant.before, mutant.after);
            try context.out.writeByte('\n');
        }
        count += source.generated.mutants.len;
    }
    try context.out.print("{d} mutants\n", .{count});

    return 0;
}

const Totals = std.EnumArray(Status, u32);

/// Writes `results.tsv` and returns the count of each status.
fn writeResults(
    context: *const Context,
    sources: []const Source,
    tests: []const Test,
    outcomes: std.AutoHashMapUnmanaged(u32, Outcome),
) !Totals {
    var totals: Totals = .initFill(0);
    var tsv: Writer.Allocating = .init(context.arena);

    for (sources) |source| {
        for (source.all_mutants) |mutant| {
            const outcome = outcomes.get(mutant.id) orelse continue;
            totals.getPtr(outcome.status).* += 1;
            const killer = if (outcome.caught_by) |index| tests[index].name else "";
            try tsv.writer.print("{t}\t{s}:{d}:{d}\t{t}\t{s}\t{s}\t{s}\n", .{
                outcome.status, source.path,   mutant.line,  mutant.column,
                mutant.kind,    mutant.before, mutant.after, killer,
            });
        }
    }

    const path = try workFile(context, "results.tsv");
    try Io.Dir.cwd().writeFile(context.io, .{ .sub_path = path, .data = tsv.written() });

    return totals;
}

fn countSame(outcomes: std.AutoHashMapUnmanaged(u32, Outcome)) u32 {
    var count: u32 = 0;
    var values = outcomes.valueIterator();
    while (values.next()) |outcome| count += @intFromBool(outcome.same_value);

    return count;
}

fn printSurvivors(context: *const Context, sources: []const Source, outcomes: std.AutoHashMapUnmanaged(u32, Outcome)) !void {
    for (sources) |source| {
        for (source.all_mutants) |mutant| {
            const outcome = outcomes.get(mutant.id) orelse continue;
            if (outcome.status != .passed) continue;
            const note = if (outcome.same_value) "   (no test gives a different value)" else "";
            const terminal = terminalOf(context);
            try context.out.writeAll("  ");
            try style.print(terminal, .place, "{s}:{d}:{d}:", .{ source.path, mutant.line, mutant.column });
            try context.out.writeByte(' ');
            try writeChange(terminal, mutant.before, mutant.after);
            try context.out.print("   {s}", .{mutant.line_text});
            try style.print(terminal, .note, "{s}", .{note});
            try context.out.writeByte('\n');
        }
    }
}

fn report(
    context: *Context,
    sources: []const Source,
    tests: []const Test,
    outcomes: std.AutoHashMapUnmanaged(u32, Outcome),
    times: Times,
) !bool {
    const out = context.out;
    const totals = try writeResults(context, sources, tests, outcomes);
    var id_count: u32 = 0;
    for (sources) |source| id_count += source.generated.id_count;
    const selected = id_count - context.deselected.count();

    const caught = totals.get(.failed) + totals.get(.crashed) + totals.get(.timeout) + totals.get(.memory);
    const survived = totals.get(.passed);
    try out.print("files: {d}, tests: {d}, mutants: {d}, selected: {d}, built alone: {d}, invalid: {d}\n", .{
        sources.len, tests.len, id_count, selected, context.built_alone, totals.get(.invalid),
    });
    const terminal = terminalOf(context);
    try style.print(terminal, .success, "caught: {d}", .{caught});
    try out.print(" (failed {d}, crashed {d}, timeout {d}, memory {d})\n", .{
        totals.get(.failed), totals.get(.crashed), totals.get(.timeout), totals.get(.memory),
    });
    const left: style.Role = if (survived > 0) .failure else .success;
    try style.print(terminal, left, "survived: {d}", .{survived});
    try out.print(" ({d} with no different value), ", .{countSame(outcomes)});
    const not_reached = totals.get(.not_reached);
    const missed: style.Role = if (not_reached > 0) .warning else .success;
    try style.print(terminal, missed, "not reached: {d}", .{not_reached});
    try out.writeByte('\n');
    const over_memory = context.stopped_builds.get(.memory);
    const over_time = context.stopped_builds.get(.time);
    if (over_memory + over_time > 0) {
        const stopped = "builds stopped at the memory limit: {d}, at the time limit: {d}, counted as invalid\n";
        try style.print(terminal, .warning, stopped, .{ over_memory, over_time });
    }
    if (caught + survived > 0) {
        const score = 100.0 * @as(f64, @floatFromInt(caught)) / @as(f64, @floatFromInt(caught + survived));
        const role: style.Role = if (survived == 0) .success else .warning;
        try style.print(terminal, role, "score: {d:.1}% of the mutants that a test reaches\n", .{score});
    }
    const overlap = if (times.together) " at the same time" else "";
    try out.print("time (ms): copy {d}, build {d} ({d} rounds), baseline {d}, run {d}, alone {d}{s}\n", .{
        times.copy, times.build, times.build_rounds, times.baseline, times.run, times.alone, overlap,
    });
    if (survived > 0) {
        try out.writeByte('\n');
        try style.print(terminal, .heading, "survived:", .{});
        try out.writeByte('\n');
        try printSurvivors(context, sources, outcomes);
    }

    const percent_min = context.options.caught_percent_min;
    if (isScoreEnough(caught, survived, not_reached, percent_min)) return true;
    try style.print(terminal, .failure, "error: the score is below {d}%\n", .{percent_min});

    return false;
}

/// Tells if the tests catch at least `percent_min` % of the mutants that they
/// reach. When they reach none of the mutants, only a limit of 0 passes.
pub fn isScoreEnough(caught: u64, survived: u64, not_reached: u64, percent_min: u8) bool {
    if (percent_min == 0) return true;
    const reached = caught + survived;
    if (reached == 0) return not_reached == 0;

    return caught * 100 >= reached * percent_min;
}

test {
    _ = @import("tests/inputs_test.zig");
    _ = @import("tests/guard_test.zig");
    _ = @import("tests/memory_test.zig");
    _ = @import("tests/score_test.zig");
    _ = @import("tests/select_test.zig");
    _ = @import("tests/sites_test.zig");
}
