//! Each command of `toolsx`, from its arguments to the call of the tool.

const std = @import("std");
const Io = std.Io;
const shell = @import("stdx").shell;
const bench_tool = @import("bench/bench.zig");
const bench_functions = @import("bench/functions.zig");
const bench_measure = @import("bench/measure.zig");
const bench_session = @import("bench/session.zig");
const callgraph_air = @import("callgraph/air.zig");
const callgraph_formats = @import("callgraph/formats.zig");
const callgraph_report = @import("callgraph/report.zig");
const callgraph_setup = @import("callgraph/setup.zig");
const callgraph_tool = @import("callgraph/callgraph.zig");
const callgraph_unused = @import("callgraph/unused.zig");
const graph = @import("callgraph/graph.zig");
const config_file = @import("config.zig");
const BenchConfig = @import("bench/config.zig").Config;
const docs_check = @import("docs/check.zig");
const docs_config = @import("docs/config.zig");
const docs_tool = @import("docs/docs.zig");
const lint_tool = @import("lint/lint.zig");
const mutate_tool = @import("mutate/mutate.zig");
const project = @import("project.zig");
const style = @import("style.zig");
const tests_tool = @import("tests/tests.zig");
const trace_tool = @import("trace/trace.zig");
const zig_build = @import("zig_build.zig");

/// Where `toolsx docs` puts the pages.
const docs_directory = ".zig-cache/toolsx/docs";
/// The largest source file that `docs` reads.
const source_bytes_max = 16 * 1024 * 1024;

/// What each command needs.
pub const Context = struct {
    /// The process.
    init: std.process.Init,
    /// The compiler.
    zig: []const u8 = "zig",
    /// The colour modes of the output.
    color: style.Modes = .{},
    /// The directory where the user is, from the root of the project. Empty at the root.
    from: []const u8 = "",
};

/// The arguments before `--`, and the arguments after it.
pub const Split = struct {
    own: []const [:0]const u8,
    build: []const [:0]const u8,
};

/// Splits the arguments at `--`. The arguments after it go to `zig build`.
pub fn splitAtDashes(args: []const [:0]const u8) Split {
    for (args, 0..) |arg, index| {
        if (std.mem.eql(u8, arg, "--")) return .{ .own = args[0..index], .build = args[index + 1 ..] };
    }

    return .{ .own = args, .build = &.{} };
}

/// Stops `init` when the current directory is not a project.
fn requireProject(io: Io) error{Reported}!void {
    const name = project.missingFile(io, .cwd()) orelse return;
    std.log.err("there is no {s} here. `toolsx init` needs build.zig and build.zig.zon.", .{name});

    return error.Reported;
}

/// Tells if the current directory has a `build.zig`.
pub fn hasBuildFile(io: Io) bool {
    Io.Dir.cwd().access(io, "build.zig", .{}) catch return false;

    return true;
}

/// The directories and files of the project that the tools check.
fn sourceEntries(context: Context) ![]const []const u8 {
    const arena = context.init.arena.allocator();
    const manifest = try project.readManifest(arena, context.init.io);

    return project.sourceEntries(arena, context.init.io, manifest.paths);
}

/// The flags of `toolsx lint`.
pub const LintFlags = struct {
    /// A file in place of `toolsx.zon`.
    config: ?[]const u8 = null,
    positional: struct { paths: []const []const u8 = &.{} },

    pub const about = "Checks the source against the rules of .tools.lint in toolsx.zon. " ++
        "Without a path, it checks the include list of the config, or the .paths of build.zig.zon.";

    pub const flags = .{
        .config = @import("stdx").flags.Flag{ .help = "A file in place of toolsx.zon" },
        .paths = @import("stdx").flags.Flag{ .help = "Files and directories to check" },
    };
};

/// `toolsx lint`.
pub fn lint(context: Context, parsed: LintFlags, caller: config_file.Caller) !u8 {
    const arena = context.init.arena.allocator();
    const io = context.init.io;
    const config: ?[]const u8 = if (parsed.config) |path|
        try project.fromStart(arena, io, context.from, path)
    else
        null;
    var given: std.ArrayList([:0]const u8) = .empty;
    for (parsed.positional.paths) |path| {
        try given.append(arena, try arena.dupeSentinel(u8, try project.fromStart(arena, io, context.from, path), 0));
    }

    var argv: std.ArrayList([:0]const u8) = .empty;
    for (try sourceEntries(context)) |path| {
        try argv.appendSlice(arena, &.{ "--default", try arena.dupeSentinel(u8, path, 0) });
    }
    try argv.appendSlice(arena, given.items);

    const settings = try config_file.load(arena, io, .cwd(), config);

    const excluded = settings.project.excluded_paths;
    // Without this, a path that the user gives passes with no file checked.
    for (given.items) |path| {
        if (!project.isExcluded(path, excluded)) continue;
        const text = try std.fmt.allocPrint(arena, " {s} is in excluded_paths, so it is not checked\n", .{path});
        try style.writeLabel(io, .stderr(), context.color.err, .warning, "warning:", text);
    }

    return lint_tool.run(context.init, settings.lintSettings(caller), excluded, argv.items, context.color.out);
}

/// `toolsx init`.
pub fn initConfig(context: Context) !u8 {
    try requireProject(context.init.io);
    config_file.writeTemplate(context.init.io, .cwd()) catch |err|
        std.process.fatal("cannot make {s}: {t}", .{ config_file.file_name, err });

    return 0;
}

/// The step of `--step`, or the `test_step` of `toolsx.zon`.
fn chooseStep(context: Context, given: ?[]const u8) ![]const u8 {
    if (given) |step| return step;

    return (try loadConfig(context)).project.test_step_name;
}

/// The `toolsx.zon` of the project, or the defaults.
fn loadConfig(context: Context) !config_file.Config {
    return config_file.load(context.init.arena.allocator(), context.init.io, .cwd(), null);
}

/// The flags of `toolsx bench`.
pub const BenchFlags = struct {
    /// The exact number of measured runs of each benchmark.
    runs: ?u32 = null,
    /// The runs of each benchmark before the measured runs.
    warmup: ?u32 = null,
    /// A run that takes longer is stopped.
    timeout: ?Io.Duration = null,
    /// Where the output of the programs goes.
    output: bench_tool.Output = .ignore,
    /// Measure the benchmarks of the bench/*_bench.zig files.
    functions: bool = false,
    /// Only the function benchmarks with this text in the name.
    filter: ?[]const u8 = null,
    /// Compare with this commit.
    since: ?[]const u8 = null,
    /// Select the commit to compare with from a list.
    pick: bool = false,
    /// Measure the build of the project.
    build: bool = false,
    /// Write the whole result to this file.
    json: ?[]const u8 = null,
    /// Make bench/ with a starter file in this directory.
    new: ?[]const u8 = null,
    positional: struct { commands: []const []const u8 = &.{} },

    pub const about = "Measures commands, the functions of bench/*_bench.zig files or the build. " ++
        "A command is one argument, such as 'zig version'. Without one, it runs the benchmarks " ++
        "of toolsx.zon.";
};

/// `toolsx bench`.
pub fn bench(context: Context, parsed: BenchFlags) !u8 {
    const arena = context.init.arena.allocator();
    const io = context.init.io;
    if (parsed.new) |directory| {
        const full = try project.fromStart(arena, io, context.from, directory);
        const path = bench_functions.create(arena, io, full) catch |err| {
            if (err != error.PathAlreadyExists) return err;
            std.log.err("{s}/bench already has that benchmark file, and it stays as it is", .{full});

            return 1;
        };
        std.log.info("made {s}", .{path});

        return 0;
    }
    if (benchConflict(parsed)) |message| {
        std.log.err("{s}", .{message});

        return 2;
    }
    const config = try loadConfig(context);
    const settings = config.tools.bench;
    const runs = parsed.runs orelse settings.runs;
    const compares = parsed.since != null or parsed.pick;
    // macOS checks a new program at its first run, which is then very slow. Thus a
    // program that was just built gets a warmup run.
    const built_now = compares or (parsed.positional.commands.len == 0 and hasBuildFile(io));
    const warmup_runs = parsed.warmup orelse @max(settings.warmup_runs, @intFromBool(built_now));
    const too_many = warmup_runs > bench_measure.runs_max or (runs orelse 1) > bench_measure.runs_max;
    if (too_many or runs == 0) {
        std.log.err("runs must be 1 to {d}, and warmup runs 0 to {d}", .{ bench_measure.runs_max, bench_measure.runs_max });

        return 2;
    }
    const subject = try benchSubject(context, parsed, config) orelse return 2;
    const seconds: ?Io.Duration = if (settings.timeout_seconds) |count| .fromSeconds(count) else null;
    var seed: u64 = undefined;
    io.random(std.mem.asBytes(&seed));

    return bench_session.run(context.init, .{
        .subject = subject,
        .options = .{
            .plan = .{ .runs = runs, .warmup_runs = warmup_runs, .alternate_runs = settings.alternate_runs },
            .timeout = parsed.timeout orelse seconds,
            .output = parsed.output,
            .seed = seed,
        },
        .zig = context.zig,
        .since = parsed.since,
        .pick = parsed.pick,
        .build_command = settings.build_command,
        .history_path = settings.history_path,
        .json_path = if (parsed.json) |path| try std.fs.path.resolve(arena, &.{ context.from, path }) else null,
        .has_build_file = hasBuildFile(io),
        .from = context.from,
    }, context.color);
}

/// Why the flags cannot go together, or null.
fn benchConflict(parsed: BenchFlags) ?[]const u8 {
    const commands = parsed.positional.commands.len > 0;
    if (commands and (parsed.functions or parsed.build)) return "give commands, --functions or --build, not two of them";
    if (parsed.functions and parsed.build) return "give --functions or --build, not both";
    if (parsed.build and (parsed.since != null or parsed.pick)) return "--build cannot compare with a commit";
    if (parsed.since != null and parsed.pick) return "give --since or --pick, not both";
    if (parsed.filter != null and !parsed.functions) return "--filter needs --functions";

    return null;
}

/// What to measure. Null after the message when there is nothing.
fn benchSubject(context: Context, parsed: BenchFlags, config: config_file.Config) !?bench_session.Subject {
    if (parsed.build) return .build;
    if (parsed.functions) return try functionSubject(context, parsed.filter, config);
    const given = parsed.positional.commands;
    if (given.len > 0) return .{ .commands = try commandTargets(context, given) };
    const targets = try configTargets(context, config.tools.bench);
    if (targets.len > 0) return .{ .configured = targets };
    std.log.err("give a command, --functions or --build, or list benchmarks in .tools.bench of {s}", .{
        config_file.file_name,
    });

    return null;
}

/// The benchmark files, and the modules of the test program of the project.
fn functionSubject(context: Context, filter: ?[]const u8, config: config_file.Config) !?bench_session.Subject {
    const arena = context.init.arena.allocator();
    const io = context.init.io;
    const excluded = config.project.excluded_paths;
    const files = try bench_functions.find(arena, io, try sourceEntries(context), excluded);
    if (files.len == 0) {
        std.log.err("there is no bench/*_bench.zig file. Make one with --new=<directory>.", .{});

        return null;
    }
    const manifest = try project.readManifest(arena, io);
    var command: ?zig_build.Command = null;
    if (hasBuildFile(io)) {
        const built = try runBuild(context, config.project.test_step_name, &.{});
        const root = config.project.root_source_file orelse try project.defaultRoot(arena, io, manifest);
        if (root) |path| command = try findCommand(context, path, config.project.test_step_name, built, null);
        if (command == null and built.commands.len > 0) command = built.commands[0];
        if (command == null and !built.passed) {
            std.log.err("zig build failed, so the modules of the project are not known", .{});

            return error.Reported;
        }
    }

    return .{ .functions = .{ .files = files, .command = command, .package_name = manifest.name, .filter = filter } };
}

/// The commands of the command line. Each one runs where the user is.
fn commandTargets(context: Context, commands: []const []const u8) ![]const bench_tool.Target {
    const arena = context.init.arena.allocator();
    const directory: ?[]const u8 = if (context.from.len > 0) context.from else null;
    const targets = try arena.alloc(bench_tool.Target, commands.len);
    for (targets, commands) |*target, command| {
        // The words live as long as the arena.
        const words = shell.split(arena, .posix, command) catch |err| {
            if (err == error.Unterminated) std.process.fatal("a quote has no end: {s}", .{command});

            return err;
        };
        if (words.items.len == 0) std.process.fatal("a command is empty", .{});
        target.* = .{ .name = command, .argv = words.items, .directory = directory };
    }

    return targets;
}

/// The benchmarks of `toolsx.zon`. Each one runs in the root of the project.
fn configTargets(context: Context, settings: BenchConfig) ![]const bench_tool.Target {
    const targets = try context.init.arena.allocator().alloc(bench_tool.Target, settings.benchmarks.len);
    for (targets, settings.benchmarks) |*target, benchmark| {
        if (benchmark.argv.len == 0) std.process.fatal("the benchmark {s} has no argv", .{benchmark.name});
        target.* = .{ .name = benchmark.name, .argv = benchmark.argv };
    }

    return targets;
}

/// The flags of `toolsx trace`.
pub const TraceFlags = struct {
    /// The most rows to show. 0 shows all.
    top: usize = trace_tool.top_default,
    /// The column that sorts the rows.
    sort: trace_tool.Order = .self,
    /// Hides the paths with less than this share of the time, in percent.
    hide_below: f64 = trace_tool.hide_below_default,
    /// The form of the output, in place of the one of `toolsx.zon`.
    format: ?trace_tool.Format = null,
    positional: struct { file: []const u8 },

    pub const about = "Shows the count and times of each span of a trace file, " ++
        "such as one that stdx.trace writes. json and zon hold everything, " ++
        "so --top and --hide-below do not change them.";
};

/// `toolsx trace`.
pub fn trace(context: Context, parsed: TraceFlags) !u8 {
    const arena = context.init.arena.allocator();
    const path = try project.fromStart(arena, context.init.io, context.from, parsed.positional.file);

    const config = try loadConfig(context);

    return trace_tool.run(context.init, path, .{
        .format = parsed.format orelse config.tools.trace.output_format,
        .top = parsed.top,
        .order = parsed.sort,
        .hide_below = parsed.hide_below,
    }, context.color);
}

/// The flags of `toolsx callgraph`.
pub const CallgraphFlags = struct {
    /// The functions that call this one.
    callers: ?[]const u8 = null,
    /// The functions that this one calls.
    callees: ?[]const u8 = null,
    /// The shortest chain between two functions, as `from,to`.
    path: ?[]const u8 = null,
    /// Each group of recursive functions.
    cycles: bool = false,
    /// The functions that no build compiles.
    unused: bool = false,
    /// How far `--callers` and `--callees` go.
    depth: u32 = 1,
    /// Also shows std and the dependencies.
    external: bool = false,
    /// `text`, `json` or `dot`.
    format: callgraph_formats.Format = .text,
    /// One `zig build` step to read, instead of `install` and the test step.
    step: ?[]const u8 = null,
    /// The compiler with the patch, instead of the one in `TOOLSX_ZIG_AIR` or `toolsx.zon`.
    compiler: ?[]const u8 = null,
    /// Builds the patched compiler and keeps it in the cache of the user.
    setup: bool = false,

    pub const about = "Builds the project with a patched compiler and answers who calls what. " ++
        "Give a function by its name or by its last parts, such as a.run. " ++
        "Arguments after `--` go to `zig build`.";
};

/// The question of the flags, without `--unused`. Null when they ask more than
/// one, or `--path` is not two names.
fn callgraphQuery(parsed: CallgraphFlags) ?callgraph_report.Query {
    const asked = [_]bool{
        parsed.callers != null, parsed.callees != null, parsed.path != null, parsed.cycles, parsed.unused,
    };
    if (std.mem.countScalar(bool, &asked, true) > 1) return null;
    if (parsed.callers) |name| return .{ .callers = name };
    if (parsed.callees) |name| return .{ .callees = name };
    if (parsed.cycles) return .cycles;
    const ends = parsed.path orelse return .summary;
    const from, const to = std.mem.cutScalar(u8, ends, ',') orelse return null;

    return .{ .path = .{ .from = from, .to = to } };
}

/// `toolsx callgraph`.
pub fn callgraph(context: Context, parsed: CallgraphFlags, build: []const [:0]const u8) !u8 {
    const arena = context.init.arena.allocator();
    const io = context.init.io;
    if (parsed.setup) return setupCompiler(context, parsed, build);
    const config = try loadConfig(context);
    const query = callgraphQuery(parsed) orelse {
        std.log.err("give one of --callers, --callees, --cycles, --unused or --path=<from>,<to>", .{});

        return 2;
    };
    if (parsed.unused and parsed.format == .dot) {
        std.log.err("the unused functions are not a graph. Use --format=text or json", .{});

        return 2;
    }
    const compiler = try callgraphCompiler(context, parsed.compiler, config.tools.callgraph.compiler_path) orelse
        return 2;
    const steps: []const []const u8 = if (parsed.step) |step|
        try arena.dupe([]const u8, &.{step})
    else
        try arena.dupe([]const u8, &.{ "install", config.project.test_step_name });
    const progress = std.Progress.start(io, .{ .root_name = "callgraph" });
    const collected = callgraph_tool.collect(arena, io, .{
        .zig = context.zig,
        .compiler = compiler,
        .steps = steps,
        .extra = build,
        .progress = progress,
    });
    // The line of the progress must be gone before the answer.
    progress.end();

    var buffer: [4096]u8 = undefined;
    var writer = Io.File.stdout().writerStreaming(io, &buffer);
    const terminal: Io.Terminal = .{ .writer = &writer.interface, .mode = context.color.out };
    var error_buffer: [4096]u8 = undefined;
    var error_writer = Io.File.stderr().writerStreaming(io, &error_buffer);
    const problems: Io.Terminal = .{ .writer = &error_writer.interface, .mode = context.color.err };
    const found = try collected;
    if (parsed.format == .text) try callgraph_report.writeIncomplete(terminal, found.failed_steps);
    const code = if (parsed.unused)
        try answerUnused(context, terminal, found, parsed.format, steps)
    else
        try answerQuery(context, terminal, problems, found, query, parsed);
    try writer.interface.flush();
    try error_writer.interface.flush();

    // An answer that can miss functions is not a pass.
    return if (code == 0 and found.failed_steps.len > 0) 1 else code;
}

/// `toolsx callgraph --setup`. It needs no project.
fn setupCompiler(context: Context, parsed: CallgraphFlags, build: []const [:0]const u8) !u8 {
    // A question or a build argument would be lost without a word.
    var others = parsed;
    others.setup = false;
    if (!std.meta.eql(others, .{}) or build.len != 0) {
        std.log.err("give --setup alone", .{});

        return 2;
    }

    return callgraph_setup.run(context.init.arena.allocator(), context.init.io, context.init.environ_map, context.zig);
}

/// The patched compiler: the flag or the variable, as a path from where the user
/// is, else the one of `toolsx.zon`, else the one of `--setup`. Writes how to
/// get one, and returns null, when there is none.
fn callgraphCompiler(context: Context, flag: ?[]const u8, configured: ?[]const u8) !?[]const u8 {
    const arena = context.init.arena.allocator();
    const io = context.init.io;
    const variable = context.init.environ_map.get(callgraph_tool.compiler_variable);
    if (callgraph_tool.compilerOfRun(flag, variable)) |given| {
        return try project.fromStart(arena, io, context.from, given);
    }
    if (configured) |path| return path;
    if (try callgraph_setup.installed(arena, io, context.init.environ_map, context.zig)) |path| return path;
    std.log.err("there is no patched compiler. Run `toolsx callgraph --setup` to build one", .{});

    return null;
}

fn answerUnused(
    context: Context,
    terminal: Io.Terminal,
    collected: callgraph_tool.Collected,
    format: callgraph_formats.Format,
    steps: []const []const u8,
) !u8 {
    const found = try findUnused(context, collected.program);
    switch (format) {
        .text => try callgraph_report.writeUnused(terminal, found, steps),
        .json => try callgraph_formats.writeUnused(terminal.writer, found, steps, collected.failed_steps),
        .dot => unreachable,
    }

    return 0;
}

fn answerQuery(
    context: Context,
    terminal: Io.Terminal,
    /// Where to say why there is no answer.
    problems: Io.Terminal,
    collected: callgraph_tool.Collected,
    query: callgraph_report.Query,
    parsed: CallgraphFlags,
) !u8 {
    const program = collected.program;
    const arena = context.init.arena.allocator();
    const config = try loadConfig(context);
    const shown = if (parsed.external)
        try allOf(arena, program.nodes.len)
    else
        try callgraph_tool.ofProject(arena, program, config.project.excluded_paths);
    const viewed = try graph.view(arena, program, shown);
    const options: callgraph_report.Options = .{
        .depth = parsed.depth,
        .allowed_cycles = config.tools.callgraph.allowed_cycles,
        .problems = problems,
        .failed_steps = collected.failed_steps,
    };
    if (parsed.format != .text) {
        return callgraph_formats.write(arena, terminal, viewed, query, options, parsed.format);
    }
    const code = try callgraph_report.write(arena, terminal, viewed, query, options);
    if (query == .summary) {
        const found = try findUnused(context, program);
        try terminal.writer.print("unused functions: {d}. See --unused.\n", .{found.unused.len});
    }

    return code;
}

fn findUnused(context: Context, program: callgraph_air.Program) !callgraph_unused.Result {
    const arena = context.init.arena.allocator();
    const config = try loadConfig(context);
    const entries = try lint_tool.sourceEntries(arena, context.init.io, try sourceEntries(context));
    const files = try callgraph_tool.readSources(arena, context.init.io, entries, config.project.excluded_paths);
    const found = callgraph_unused.find(arena, files, program) catch |err| {
        if (err == error.OutOfMemory) return err;
        std.log.err("a source file does not parse. See `toolsx lint`.", .{});

        return error.Reported;
    };

    return callgraph_unused.without(arena, found, config.tools.callgraph.extra_roots);
}

fn allOf(arena: std.mem.Allocator, count: usize) ![]const bool {
    const shown = try arena.alloc(bool, count);
    @memset(shown, true);

    return shown;
}

/// The flags of `toolsx tests`.
pub const TestsFlags = struct {
    /// The `zig build` step that runs the tests, instead of the one in `toolsx.zon`.
    step: ?[]const u8 = null,

    pub const about = "Runs `zig build <step>`. It fails when a test fails, or when a `test` block " ++
        "never runs. Arguments after `--` go to `zig build`.";
};

/// `toolsx tests`.
pub fn testsCommand(context: Context, parsed: TestsFlags, build: []const [:0]const u8) !u8 {
    const built = try runBuild(context, try chooseStep(context, parsed.step), build);

    return @intFromBool(!try judgeTests(context, built));
}

/// Writes the tests that never run in the programs of `built`. Returns true when
/// there are none, and the tests passed.
pub fn judgeTests(context: Context, built: zig_build.Result) !bool {
    const all_run = try reportUnrun(context, built);

    return built.passed and all_run;
}

/// Runs the step of the project that compiles its test programs.
pub fn runBuild(context: Context, step: []const u8, extra: []const [:0]const u8) !zig_build.Result {
    return runBuildWithin(context, step, extra, null);
}

/// As `runBuild`, with a time limit. Null sets no limit.
fn runBuildWithin(
    context: Context,
    step: []const u8,
    extra: []const [:0]const u8,
    time_max: ?Io.Duration,
) !zig_build.Result {
    const arena = context.init.arena.allocator();
    const io = context.init.io;
    if (!hasBuildFile(io)) {
        std.log.err("there is no build.zig here, so there are no test programs", .{});

        return error.Reported;
    }

    const line = try std.fmt.allocPrint(arena, "toolsx: zig build {s}", .{step});
    try style.writeLabel(io, .stderr(), context.color.err, .note, line, "\n");

    var args: std.ArrayList([:0]const u8) = .empty;
    // The output of `zig` goes to a pipe here, so `zig` needs to be told.
    if (context.color.err != .no_color) try args.appendSlice(arena, &.{ "--color", "on" });
    try args.appendSlice(arena, extra);

    const gpa = context.init.gpa;

    return zig_build.runWithin(arena, gpa, io, context.zig, step, args.items, .tests, time_max) catch |err| {
        if (err != error.TimedOut) return err;
        const seconds = time_max.?.toSeconds();
        const message = "zig build {s} ran for more than {d} s and was stopped. Set a higher --build-timeout.";
        std.log.err(message, .{ step, seconds });

        return error.Reported;
    };
}

/// Writes the tests that never run in the programs of `built`. Returns true when
/// there are none.
fn reportUnrun(context: Context, built: zig_build.Result) !bool {
    const arena = context.init.arena.allocator();
    const io = context.init.io;
    const paths = try sourceEntries(context);

    var buffer: [4096]u8 = undefined;
    var stdout = Io.File.stdout().writerStreaming(io, &buffer);
    const terminal: Io.Terminal = .{ .writer = &stdout.interface, .mode = context.color.out };
    const excluded = (try loadConfig(context)).project.excluded_paths;
    const passed = try tests_tool.report(arena, context.init.gpa, io, terminal, built, paths, excluded);
    if (!built.passed) {
        try style.print(terminal, .warning, "note:", .{});
        try stdout.interface.writeAll(" zig build failed, so this result can be incomplete.\n");
    }
    try stdout.interface.flush();

    return passed;
}

/// `toolsx mutate`.
pub fn mutate(
    /// The process.
    context: Context,
    /// The flags.
    parsed: mutate_tool.Flags,
    /// Whether a person or `check` runs it.
    caller: config_file.Caller,
    /// A `zig build` run that the caller has. Null when there is none.
    built: ?zig_build.Result,
) !u8 {
    const arena = context.init.arena.allocator();
    const io = context.init.io;
    const rebased = try mutate_tool.rebaseFlags(arena, io, context.from, parsed);
    var options = try mutate_tool.parseOptions(arena, io, rebased, caller);
    // The paths of the flags are relative to the project.
    if (!std.mem.eql(u8, options.dir, ".")) {
        try std.process.setCurrentPath(io, options.dir);
        options.dir = ".";
    }

    const manifest = try project.readManifest(arena, io);
    if (options.root.len == 0) {
        options.root = try project.defaultRoot(arena, io, manifest) orelse {
            std.log.err("give the root file, such as src/root.zig", .{});

            return error.Reported;
        };
    }
    if (options.package_paths.items.len == 0) try options.package_paths.appendSlice(arena, try sourceEntries(context));
    if (std.mem.eql(u8, options.zig, "zig")) options.zig = context.zig;
    if (options.modules.items.len == 0 and !options.list) try addBuildModules(context, &options, built);

    return mutate_tool.run(context.init, options, context.color.out);
}

/// Adds the modules that the root imports, from the test program of the project
/// with the same root. Without one, the root has no modules.
fn addBuildModules(context: Context, options: *mutate_tool.Options, built: ?zig_build.Result) !void {
    const arena = context.init.arena.allocator();
    const time_max = mutate_tool.buildTimeMax(options.*);
    const found = try findModules(context, options.root, options.test_step, built, time_max) orelse return;
    for (found[0].imports) |import| {
        const module = findModule(found, import) orelse continue;
        if (module.imports.len > 0) {
            std.log.err("mutate cannot use the module {s}, because it imports a module", .{module.name});

            return error.Reported;
        }
        const path = module.path orelse continue;
        try options.modules.append(arena, .{ .name = module.name, .path = path });
    }
}

/// The modules of the test program of the project whose root is `root`, the root
/// module first. Null when the project has no such program.
fn findModules(
    context: Context,
    root: []const u8,
    step: []const u8,
    built: ?zig_build.Result,
    time_max: Io.Duration,
) !?[]const zig_build.Module {
    const arena = context.init.arena.allocator();
    if (!hasBuildFile(context.init.io)) return null;
    const command = try findCommand(context, root, step, built, time_max) orelse return null;

    return try zig_build.modules(arena, command.argv);
}

/// The test compile of the project whose root is `root`. Without `known`, it runs
/// `step`, for at most `time_max`.
fn findCommand(
    context: Context,
    root: []const u8,
    step: []const u8,
    known: ?zig_build.Result,
    time_max: ?Io.Duration,
) !?zig_build.Command {
    const arena = context.init.arena.allocator();
    const io = context.init.io;
    const wanted = Io.Dir.cwd().realPathFileAlloc(io, root, arena) catch return null;
    const built = known orelse try runBuildWithin(context, step, &.{}, time_max);

    for (built.commands) |command| {
        const path = try zig_build.rootPath(arena, command) orelse continue;
        const real = Io.Dir.cwd().realPathFileAlloc(io, path, arena) catch continue;
        if (std.mem.eql(u8, real, wanted)) return command;
    }

    return null;
}

fn findModule(found: []const zig_build.Module, import: []const u8) ?zig_build.Module {
    // `--dep name=module` gives a module another name. `--dep name` keeps it.
    const at = std.mem.findScalar(u8, import, '=');
    const wanted = if (at) |index| import[index + 1 ..] else import;
    for (found) |module| {
        if (std.mem.eql(u8, module.name, wanted)) return module;
    }

    return null;
}

/// The flags of `toolsx docs`.
pub const DocsFlags = struct {
    /// Check the doc comments, and build no pages. The argument is then a file or
    /// a directory to check.
    check: bool = false,
    /// The port of the server. 0 lets the system select a free port.
    port: ?u16 = null,
    /// Do not open a browser.
    no_open_browser: bool = false,
    /// `name=path` of a module that the root imports. Without it, the modules
    /// come from the test program of the project.
    module: []const []const u8 = &.{},
    /// The `zig build` step that shows the modules, instead of the one in `toolsx.zon`.
    step: ?[]const u8 = null,
    positional: struct { root: ?[]const u8 = null },

    pub const about = "Builds the API pages of a root file, serves them and opens them.";
};

/// `toolsx docs`.
pub fn docs(context: Context, parsed: DocsFlags) !u8 {
    if (parsed.check) return docsCheck(context, parsed.positional.root, .standalone);
    const arena = context.init.arena.allocator();
    const io = context.init.io;
    const manifest = try project.readManifest(arena, io);
    const config = try loadConfig(context);
    const given: ?[]const u8 = if (parsed.positional.root) |path|
        try project.fromStart(arena, io, context.from, path)
    else
        config.project.root_source_file;
    const root = given orelse try project.defaultRoot(arena, io, manifest) orelse
        std.process.fatal("give the root file, such as src/root.zig", .{});
    const name = manifest.name orelse std.fs.path.stem(root);

    try Io.Dir.cwd().createDirPath(io, docs_directory);
    if (!try buildPages(context, root, name, parsed)) return 1;
    try docs_tool.serve(context.init, .{
        .dir = docs_directory,
        .port = parsed.port orelse config.tools.docs.server_port,
        .no_open_browser = parsed.no_open_browser or !config.tools.docs.open_in_browser_after_start,
        .source = std.fs.path.dirname(root) orelse ".",
    });

    return 0;
}

/// `toolsx docs --check [path]`.
pub fn docsCheck(
    /// The process.
    context: Context,
    /// A file or a directory to check. Null checks the project.
    given: ?[]const u8,
    /// Whether a person or `check` runs it.
    caller: config_file.Caller,
) !u8 {
    const arena = context.init.arena.allocator();
    const io = context.init.io;
    const settings = try loadConfig(context);
    const paths: []const []const u8 = if (given) |path|
        try arena.dupe([]const u8, &.{try project.fromStart(arena, io, context.from, path)})
    else
        try lint_tool.sourceEntries(arena, io, try sourceEntries(context));
    const rules = settings.docsSettings(caller).rules orelse docs_config.default_rules;

    return docs_check.run(context.init, rules, paths, settings.project.excluded_paths, context.color.out);
}

/// Builds the API pages of `root`, with the modules of the project when its
/// sources import one. Returns false, after the errors, when Zig cannot.
fn buildPages(context: Context, root: []const u8, name: []const u8, parsed: DocsFlags) !bool {
    const arena = context.init.arena.allocator();
    const io = context.init.io;
    var argv: std.ArrayList([]const u8) = .empty;
    try argv.appendSlice(arena, &.{ context.zig, "build-obj" });
    for (parsed.module) |module| {
        const cut = std.mem.findScalar(u8, module, '=') orelse std.process.fatal("--module needs name=path", .{});
        try argv.appendSlice(arena, &.{ "--dep", module[0..cut] });
    }
    try argv.append(arena, try std.fmt.allocPrint(arena, "-Mroot={s}", .{root}));
    for (parsed.module) |module| {
        const rebased = try project.moduleFromStart(arena, io, context.from, module);
        try argv.append(arena, try std.fmt.allocPrint(arena, "-M{s}", .{rebased}));
    }
    const emit = try std.fmt.allocPrint(arena, "-femit-docs={s}", .{docs_directory});
    try argv.appendSlice(arena, &.{ "--name", name, emit, "-fno-emit-bin", "--cache-dir", ".zig-cache" });

    const from_project = parsed.module.len == 0 and hasBuildFile(io);
    // Zig compiles a root alone when nothing uses an import of a module, such as
    // `pub const bench = @import("bench")`. Then the pages do not have the module.
    var project_errors: ?[]const u8 = null;
    if (from_project and try usesModules(context, root)) {
        project_errors = try buildFromProject(context, root, name, parsed.step);
        if (project_errors) |errors| if (errors.len == 0) return true;
    }

    const alone = try compile(context, argv.items, null);
    if (alone.len == 0) {
        if (project_errors != null) std.log.warn("the pages do not have the modules of the project", .{});

        return true;
    }
    if (!from_project) return fail(io, alone);
    const errors = project_errors orelse try buildFromProject(context, root, name, parsed.step) orelse
        return fail(io, alone);
    if (errors.len == 0) return true;

    return fail(io, errors);
}

/// True when a file beside or below `root` imports a module by its name.
fn usesModules(context: Context, root: []const u8) !bool {
    const arena = context.init.arena.allocator();
    const io = context.init.io;
    const excluded = (try loadConfig(context)).project.excluded_paths;
    const directory = std.fs.path.dirname(root) orelse ".";

    for (try lint_tool.collectPaths(arena, io, &.{directory}, excluded)) |path| {
        const source = try Io.Dir.cwd().readFileAllocOptions(io, path, arena, .limited(source_bytes_max), .of(u8), 0);
        if (docs_tool.importsModule(source)) return true;
    }

    return false;
}

/// Builds the pages with the modules of the test program whose root is `root`.
/// Returns the errors of Zig, nothing when it passed, and null when the project
/// has no such program.
fn buildFromProject(context: Context, root: []const u8, name: []const u8, step: ?[]const u8) !?[]const u8 {
    const arena = context.init.arena.allocator();
    const command = try findCommand(context, root, try chooseStep(context, step), null, null) orelse return null;
    const copy = try zig_build.docsArgs(arena, command.argv, name, docs_directory);

    return try compile(context, copy, command.cwd);
}

/// Runs the compiler. Returns its errors, or nothing when it passed.
fn compile(context: Context, argv: []const []const u8, cwd: ?[]const u8) ![]const u8 {
    const directory: std.process.Child.Cwd = if (cwd) |path| .{ .path = path } else .inherit;
    const output = try std.process.run(context.init.gpa, context.init.io, .{ .argv = argv, .cwd = directory });
    defer context.init.gpa.free(output.stdout);
    defer context.init.gpa.free(output.stderr);
    if (output.term == .exited and output.term.exited == 0) return "";
    if (output.stderr.len == 0) return "the compiler failed without a message\n";

    return context.init.arena.allocator().dupe(u8, output.stderr);
}

fn fail(io: Io, errors: []const u8) !bool {
    try Io.File.stderr().writeStreamingAll(io, errors);

    return false;
}

test {
    _ = @import("tests/commands_test.zig");
}
