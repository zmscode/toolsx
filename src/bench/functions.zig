//! Finds the benchmark files of a project, builds them into one program with the
//! harness of `stdx.bench`, and runs one benchmark at a time.
//!
//! The project needs no change. The program gets the modules of a test compile of
//! the project, and each module is built with `-O fast`.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const stdx = @import("stdx");
const bench = @import("bench.zig");
const project = @import("../project.zig");
const zig_build = @import("../zig_build.zig");

const harness_source = @embedFile("stdx_bench_harness");
const runner_source = @embedFile("stdx_bench_runner");
/// The largest file that the tool reads or copies.
const file_bytes_max = 16 * 1024 * 1024;

/// One benchmark and one size.
pub const Case = struct {
    /// The name after the file, such as `hash.benchWyhash`.
    name: []const u8,
    size: ?usize,
};

/// True for `*_bench.zig` in a `bench` directory.
pub fn isBenchFile(path: []const u8) bool {
    if (!std.mem.endsWith(u8, path, "_bench.zig")) return false;
    const directory = std.fs.path.dirname(path) orelse return false;

    return std.mem.eql(u8, std.fs.path.basename(directory), "bench");
}

/// The benchmark files in `entries`, sorted.
pub fn find(
    /// Owns the result.
    arena: Allocator,
    io: Io,
    /// Files and directories, from the current directory.
    entries: []const []const u8,
    excluded: []const []const u8,
) ![]const []const u8 {
    var found: std.ArrayList([]const u8) = .empty;
    for (entries) |entry| {
        var directory = Io.Dir.cwd().openDir(io, entry, .{ .iterate = true }) catch |err| {
            if (err != error.NotDir) return err;
            if (isBenchFile(entry) and !project.isExcluded(entry, excluded)) try found.append(arena, entry);
            continue;
        };
        defer directory.close(io);
        var walker = try directory.walk(arena);
        defer walker.deinit();
        while (try walker.next(io)) |item| {
            if (item.kind != .file) continue;
            const path = try std.fs.path.join(arena, &.{ entry, item.path });
            if (isBenchFile(path) and !project.isExcluded(path, excluded)) try found.append(arena, path);
        }
    }
    std.mem.sort([]const u8, found.items, {}, isBefore);

    return found.items;
}

fn isBefore(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}

/// The root file of the module that holds the benchmark files. A benchmark file
/// has the name of its file without `_bench`.
pub fn rootSource(arena: Allocator, files: []const []const u8) Allocator.Error![]const u8 {
    var text: std.ArrayList(u8) = .empty;
    var names: std.ArrayList([]const u8) = .empty;
    for (files) |path| {
        const stem = std.fs.path.stem(path);
        var name = stem[0 .. stem.len - "_bench".len];
        var number: usize = 1;
        // Two directories can hold a file with the same name.
        while (isOneOf(name, names.items)) {
            number += 1;
            name = try std.fmt.allocPrint(arena, "{s}_{d}", .{ stem[0 .. stem.len - "_bench".len], number });
        }
        try names.append(arena, name);
        const line = try std.fmt.allocPrint(arena, "pub const @\"{s}\" = @import(\"tree/{s}\");\n", .{ name, path });
        try text.appendSlice(arena, line);
    }

    return text.items;
}

fn isOneOf(name: []const u8, names: []const []const u8) bool {
    for (names) |other| {
        if (std.mem.eql(u8, name, other)) return true;
    }

    return false;
}

/// What the compile of the program needs.
pub const Compile = struct {
    zig: []const u8,
    /// A test compile of the project, for its modules. Null for no modules.
    command: ?zig_build.Command,
    /// The name that a benchmark file imports the root module of the project by.
    package_name: ?[]const u8,
    /// The directory for the generated files, from the current directory.
    work: []const u8,
    /// The directory with the files to measure. Null is the current directory.
    tree: ?[]const u8 = null,
};

/// The modules of a command, split into the arguments of each one.
const Segments = struct {
    modules: []const []const []const u8,
    rest: []const []const u8,
};

const dropped_with_value = [_][]const u8{ "--test-runner", "--test-cmd", "--test-filter", "--name" };
const dropped = [_][]const u8{ "--listen=-", "--test-no-exec", "--test-cmd-bin", "-fno-emit-bin" };

fn splitModules(arena: Allocator, argv: []const []const u8) Allocator.Error!Segments {
    var modules: std.ArrayList([]const []const u8) = .empty;
    var pending: std.ArrayList([]const u8) = .empty;
    var index: usize = 0;
    while (index < argv.len) : (index += 1) {
        const arg = argv[index];
        if (isOneOf(arg, &dropped_with_value)) {
            index += 1;
            continue;
        }
        const skipped = isOneOf(arg, &dropped) or std.mem.startsWith(u8, arg, "-femit-bin") or
            std.mem.startsWith(u8, arg, "-O");
        if (skipped) continue;
        try pending.append(arena, arg);
        if (std.mem.startsWith(u8, arg, "-M")) try modules.append(arena, try pending.toOwnedSlice(arena));
    }

    return .{ .modules = modules.items, .rest = pending.items };
}

/// The path of a module file for the compile. A file of the project comes from
/// `tree`. Packages and generated files come from the current directory.
fn modulePath(arena: Allocator, io: Io, options: Compile, path: []const u8) ![]const u8 {
    const command_cwd = if (options.command) |command| command.cwd else null;
    const here = try zig_build.inDirectory(arena, command_cwd, path);
    const tree = options.tree orelse return here;
    const generated = std.mem.startsWith(u8, here, "zig-pkg") or std.mem.startsWith(u8, here, ".zig-cache");
    if (generated or std.fs.path.isAbsolute(here)) return here;
    const old = try std.fs.path.join(arena, &.{ tree, here });
    Io.Dir.cwd().access(io, old, .{}) catch return here;

    return old;
}

/// Adds the modules of the project after those of the harness. The root module of
/// the command gets the name `project`.
fn appendProject(arena: Allocator, io: Io, argv: *std.ArrayList([]const u8), options: Compile, segments: Segments) !void {
    const found = try zig_build.modules(arena, options.command.?.argv);
    const root_name = found[0].name;
    for (segments.modules, 0..) |segment, module_index| {
        for (segment, 0..) |arg, index| {
            const is_dependency = index > 0 and std.mem.eql(u8, segment[index - 1], "--dep");
            if (is_dependency) {
                try argv.append(arena, try renamed(arena, arg, root_name));
            } else if (std.mem.cutPrefix(u8, arg, "-M")) |module| {
                const cut = std.mem.findScalar(u8, module, '=') orelse module.len;
                const name = if (module_index == 0) "project" else module[0..cut];
                const path = try modulePath(arena, io, options, module[@min(cut + 1, module.len)..]);
                try argv.append(arena, "-Ofast");
                try argv.append(arena, try std.fmt.allocPrint(arena, "-M{s}={s}", .{ name, path }));
            } else try argv.append(arena, arg);
        }
    }
}

/// A `--dep` value that names the root module, with its new name.
fn renamed(arena: Allocator, dependency: []const u8, root_name: []const u8) Allocator.Error![]const u8 {
    const cut = std.mem.findScalar(u8, dependency, '=');
    const name = dependency[0 .. cut orelse dependency.len];
    const target = if (cut) |at| dependency[at + 1 ..] else dependency;
    if (!std.mem.eql(u8, target, root_name)) return dependency;

    return std.fmt.allocPrint(arena, "{s}=project", .{name});
}

/// The `--dep` arguments of the benchmark files: the harness, each module that the
/// root of the project imports, and the project under its package name.
fn appendImports(arena: Allocator, argv: *std.ArrayList([]const u8), options: Compile) !void {
    try argv.appendSlice(arena, &.{ "--dep", "bench=toolsx_bench" });
    const command = options.command orelse return;
    const found = try zig_build.modules(arena, command.argv);
    if (found.len == 0) return;
    var has_package = false;
    for (found[0].imports) |import| {
        const cut = std.mem.findScalar(u8, import, '=') orelse import.len;
        const name = import[0..cut];
        if (std.mem.eql(u8, name, "bench")) continue;
        if (options.package_name) |package| has_package = has_package or std.mem.eql(u8, name, package);
        try argv.appendSlice(arena, &.{ "--dep", try renamed(arena, import, found[0].name) });
    }
    const package = options.package_name orelse return;
    if (has_package) return;
    try argv.appendSlice(arena, &.{ "--dep", try std.fmt.allocPrint(arena, "{s}=project", .{package}) });
}

/// The command that builds the program into `binary`.
pub fn compileArgs(arena: Allocator, io: Io, options: Compile, binary: []const u8) ![]const []const u8 {
    var argv: std.ArrayList([]const u8) = .empty;
    const runner = try std.fmt.allocPrint(arena, "-Mroot={s}/runner.zig", .{options.work});
    try argv.appendSlice(arena, &.{ options.zig, "build-exe", "--dep", "bench=toolsx_bench" });
    try argv.appendSlice(arena, &.{ "--dep", "benchmarks", "-Ofast", runner });
    try appendImports(arena, &argv, options);
    const root = try std.fmt.allocPrint(arena, "-Mbenchmarks={s}/root.zig", .{options.work});
    const harness = try std.fmt.allocPrint(arena, "-Mtoolsx_bench={s}/bench.zig", .{options.work});
    try argv.appendSlice(arena, &.{ "-Ofast", root, "-Ofast", harness });
    if (options.command) |command| {
        const segments = try splitModules(arena, command.argv[2..]);
        try appendProject(arena, io, &argv, options, segments);
        try argv.appendSlice(arena, segments.rest);
    }
    const emit = try std.fmt.allocPrint(arena, "-femit-bin={s}", .{binary});
    try argv.appendSlice(arena, &.{ "--name", "toolsx_bench_runner", emit });

    return argv.items;
}

/// Writes the generated files, builds the program and returns its path. The
/// errors of the compiler go to standard error.
pub fn build(
    /// Owns the result.
    arena: Allocator,
    gpa: Allocator,
    io: Io,
    options: Compile,
    /// The benchmark files, from the current directory.
    files: []const []const u8,
) ![]const u8 {
    const cwd = Io.Dir.cwd();
    try cwd.createDirPath(io, options.work);
    var work = try cwd.openDir(io, options.work, .{});
    defer work.close(io);
    try work.writeFile(io, .{ .sub_path = "bench.zig", .data = harness_source });
    try work.writeFile(io, .{ .sub_path = "runner.zig", .data = runner_source });
    try work.writeFile(io, .{ .sub_path = "root.zig", .data = try rootSource(arena, files) });
    // A benchmark file imports the files beside it, so they must be in its module.
    work.deleteFile(io, "tree") catch |err| if (err != error.FileNotFound) return err;
    const tree = try cwd.realPathFileAlloc(io, options.tree orelse ".", arena);
    try work.symLink(io, tree, "tree", .{ .is_directory = true });

    const binary = try std.fmt.allocPrint(arena, "{s}/runner", .{options.work});
    const argv = try compileArgs(arena, io, options, binary);
    var result = try stdx.os.run(gpa, io, argv, .{ .stdout = .discard, .stop_children = true });
    defer result.deinit(gpa);
    if (result.ok()) return binary;
    try Io.File.stderr().writeStreamingAll(io, result.stderr);

    return error.CompileFailed;
}

const Listed = struct { name: []const u8, sizes: []const usize };

/// The benchmarks of a program, with one case for each size.
pub fn list(arena: Allocator, gpa: Allocator, io: Io, binary: []const u8, work: []const u8) ![]const Case {
    const path = try std.fmt.allocPrint(arena, "{s}/list.zon", .{work});
    var result = try stdx.os.run(gpa, io, &.{ binary, "list", path }, .{ .stdout = .discard });
    defer result.deinit(gpa);
    if (!result.ok()) return error.ListFailed;
    const listed = try stdx.zon.read([]const Listed, arena, io, .cwd(), path, .{});

    var cases: std.ArrayList(Case) = .empty;
    for (listed.value) |one| {
        if (one.sizes.len == 0) try cases.append(arena, .{ .name = one.name, .size = null });
        for (one.sizes) |size| try cases.append(arena, .{ .name = one.name, .size = size });
    }

    return cases.items;
}

/// What the harness writes for one benchmark.
const Written = struct {
    name: []const u8,
    size: usize,
    iterations: u64,
    allocations: u64,
    bytes: u64,
    iteration_bytes: u64,
    samples_ns: []const u64,
};

/// The name in the report, such as `hash.benchWyhash 1000`.
pub fn displayName(arena: Allocator, case: Case) Allocator.Error![]const u8 {
    const size = case.size orelse return case.name;

    return std.fmt.allocPrint(arena, "{s} {d}", .{ case.name, size });
}

/// The result of one benchmark from what the harness wrote.
fn measuredOf(arena: Allocator, case: Case, written: Written) Allocator.Error!bench.Measured {
    const iterations: f64 = @floatFromInt(@max(written.iterations, 1));
    const times = try arena.alloc(f64, written.samples_ns.len);
    var total: f64 = 0;
    for (times, written.samples_ns) |*time, sample| {
        time.* = @as(f64, @floatFromInt(sample)) / iterations;
        total += time.*;
    }
    const sample_count: f64 = @floatFromInt(@max(times.len, 1));
    const runs = iterations * sample_count;
    const mean = total / sample_count;
    const handled: f64 = @floatFromInt(written.iteration_bytes);

    return .{
        .name = try displayName(arena, case),
        .times_ns = times,
        .iterations = written.iterations,
        .allocations = @as(f64, @floatFromInt(written.allocations)) / runs,
        .bytes = @as(f64, @floatFromInt(written.bytes)) / runs,
        .bytes_per_second = if (handled > 0 and mean > 0) handled * std.time.ns_per_s / mean else null,
        .group = case.name,
        .size = case.size,
    };
}

/// Runs one benchmark. A panic or an error of the benchmark gives a failure.
pub fn run(
    /// Owns the result.
    arena: Allocator,
    gpa: Allocator,
    io: Io,
    binary: []const u8,
    work: []const u8,
    case: Case,
    timeout: ?Io.Duration,
) !bench.Measured {
    const path = try std.fmt.allocPrint(arena, "{s}/result.zon", .{work});
    var argv: std.ArrayList([]const u8) = .empty;
    try argv.appendSlice(arena, &.{ binary, "run", case.name, path });
    if (case.size) |size| try argv.append(arena, try std.fmt.allocPrint(arena, "--size={d}", .{size}));
    var result = try stdx.os.run(gpa, io, argv.items, .{
        .stdout = .discard,
        .timeout = timeout,
        .stop_children = true,
    });
    defer result.deinit(gpa);
    if (!result.ok()) {
        try Io.File.stderr().writeStreamingAll(io, result.stderr);

        return .{
            .name = try displayName(arena, case),
            .times_ns = &.{},
            .failure = if (result.status == .timed_out) .timed_out else .no_result,
            .group = case.name,
            .size = case.size,
        };
    }
    const written = try stdx.zon.read(Written, arena, io, .cwd(), path, .{});

    return measuredOf(arena, case, written.value);
}

/// The first file of a new benchmark.
const starter =
    \\const std = @import("std");
    \\const Bench = @import("bench").Bench;
    \\
    \\/// Each benchmark of this file runs one time for each size.
    \\pub const sizes = [_]usize{ 1_000, 10_000, 100_000 };
    \\
    \\pub fn benchHash(b: *Bench) !void {
    \\    // The setup before the loop is not timed.
    \\    const bytes = try b.gpa.alloc(u8, b.size);
    \\    defer b.gpa.free(bytes);
    \\    @memset(bytes, 'a');
    \\
    \\    while (b.loop()) b.keep(std.hash.Wyhash.hash(0, bytes));
    \\}
    \\
;

/// Makes `<directory>/bench/<name>_bench.zig`, and returns its path. It does not
/// replace a file.
pub fn create(arena: Allocator, io: Io, directory: []const u8) ![]const u8 {
    const full = try Io.Dir.cwd().realPathFileAlloc(io, directory, arena);
    const name = std.fs.path.basename(full);
    const parent = try std.fs.path.join(arena, &.{ directory, "bench" });
    try Io.Dir.cwd().createDirPath(io, parent);
    const path = try std.fmt.allocPrint(arena, "{s}/{s}_bench.zig", .{ parent, name });
    const file = try Io.Dir.cwd().createFile(io, path, .{ .exclusive = true });
    defer file.close(io);
    try file.writeStreamingAll(io, starter);

    return path;
}
