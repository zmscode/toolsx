//! Each command of `toolsx`, from its arguments to the call of the tool.

const std = @import("std");
const Io = std.Io;
const flags = @import("stdx").flags;
const config_file = @import("config.zig");
const docs_tool = @import("docs/docs.zig");
const lint_tool = @import("lint/lint.zig");
const mutate_tool = @import("mutate/mutate.zig");
const project = @import("project.zig");
const style = @import("style.zig");
const unrun_tool = @import("unrun_tests/unrun_tests.zig");
const zig_build = @import("zig_build.zig");

/// Where `toolsx docs` puts the pages.
const docs_directory = ".zig-cache/toolsx/docs";

/// What each command needs.
pub const Context = struct {
    /// The process.
    init: std.process.Init,
    /// The compiler.
    zig: []const u8 = "zig",
    /// The colour modes of the output.
    color: style.Modes = .{},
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

/// Parses the flags of a command. For `--help` or wrong flags, it writes the text
/// and ends the process.
pub fn parseFlags(
    /// The flags.
    comptime T: type,
    /// The process.
    context: Context,
    /// The command, for messages.
    name: []const u8,
    /// The arguments of the command.
    args: []const [:0]const u8,
) T {
    const arena = context.init.arena.allocator();
    var output: Io.Writer.Allocating = .init(arena);
    const options: flags.Options = .{ .program = name, .output = &output.writer };

    return flags.parseSlice(T, arena, args, options) catch |err| {
        const failed = err != error.Help;
        const file: Io.File = if (failed) .stderr() else .stdout();
        // The process ends now, so there is no better place to report a failed write.
        file.writeStreamingAll(context.init.io, output.written()) catch {};
        std.process.exit(if (failed) 2 else 0);
    };
}

/// Stops a command when the current directory is not a project.
pub fn requireProject(io: Io) error{Reported}!void {
    const name = project.missingFile(io, .cwd()) orelse return;
    std.log.err("there is no {s} here. Run toolsx in a project with build.zig and build.zig.zon.", .{name});

    return error.Reported;
}

/// Tells if the arguments ask for the help text.
pub fn hasHelp(args: []const [:0]const u8) bool {
    for (args) |arg| {
        if (std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) return true;
    }

    return false;
}

/// The directories and files of the project that the tools check.
fn sourceEntries(context: Context) ![]const []const u8 {
    const arena = context.init.arena.allocator();
    const manifest = try project.readManifest(arena, context.init.io);

    return project.sourceEntries(arena, context.init.io, manifest.paths);
}

/// `toolsx fmt-check`.
pub fn fmtCheck(context: Context, args: []const [:0]const u8) !u8 {
    _ = parseFlags(struct {
        pub const about = "Fails when a file does not have the format of `zig fmt`. It changes no file.";
    }, context, "toolsx fmt-check", args);

    const arena = context.init.arena.allocator();
    const io = context.init.io;
    const entries = try sourceEntries(context);
    if (entries.len == 0) return 0;

    var argv: std.ArrayList([]const u8) = .empty;
    try argv.appendSlice(arena, &.{ context.zig, "fmt", "--check" });
    for ((try loadConfig(context)).project.excluded_paths) |path| {
        try argv.appendSlice(arena, &.{ "--exclude", path });
    }
    try argv.appendSlice(arena, entries);
    // `zig fmt` writes from the start of a redirected file, over the lines before it.
    const output = try std.process.run(context.init.gpa, io, .{ .argv = argv.items });
    defer context.init.gpa.free(output.stdout);
    defer context.init.gpa.free(output.stderr);
    var buffer: [1024]u8 = undefined;
    var stdout = Io.File.stdout().writerStreaming(io, &buffer);
    const terminal: Io.Terminal = .{ .writer = &stdout.interface, .mode = context.color.out };
    var files = std.mem.tokenizeScalar(u8, output.stdout, '\n');
    while (files.next()) |file| {
        try style.print(terminal, .warning, "{s}", .{file});
        try stdout.interface.writeByte('\n');
    }
    try stdout.interface.flush();
    try Io.File.stderr().writeStreamingAll(io, output.stderr);
    if (output.term == .exited and output.term.exited == 0) return 0;
    const rest = " run `zig fmt` on these files.\n";
    try style.writeLabel(io, .stderr(), context.color.err, .failure, "error:", rest);

    return 1;
}

/// `toolsx lint [--config=<file>] [path...]`.
pub fn lint(context: Context, args: []const [:0]const u8, caller: config_file.Caller) !u8 {
    const arena = context.init.arena.allocator();
    const io = context.init.io;
    if (hasHelp(args)) {
        try style.writeUsage(io, .stdout(), context.color.out, lint_usage);

        return 0;
    }
    var config: ?[]const u8 = null;
    var given: std.ArrayList([:0]const u8) = .empty;
    for (args) |arg| {
        if (std.mem.startsWith(u8, arg, "--config=")) {
            config = arg["--config=".len..];
            continue;
        }
        if (std.mem.startsWith(u8, arg, "-")) {
            std.process.fatal("unknown flag {s}\n{s}", .{ arg, lint_usage });
        }
        try given.append(arena, arg);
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

const lint_usage =
    \\usage: toolsx lint [--config=<file>] [path...]
    \\
    \\It checks the paths, or the `include` list of the config, or the `.paths` of
    \\build.zig.zon. The config is .tools.lint of toolsx.zon, if there is one.
    \\`toolsx init` makes that file.
    \\
;

/// `toolsx init`.
pub fn initConfig(context: Context, args: []const [:0]const u8) !u8 {
    _ = parseFlags(struct {
        pub const about = "Makes toolsx.zon with each setting. It does not replace a file.";
    }, context, "toolsx init", args);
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

/// The flags of `toolsx unrun-tests`.
const UnrunFlags = struct {
    /// The `zig build` step that runs the tests, instead of the one in `toolsx.zon`.
    step: ?[]const u8 = null,

    pub const about = "Fails when a `test` block never runs. It runs `zig build <step>` first. " ++
        "Arguments after `--` go to `zig build`.";
};

/// `toolsx unrun-tests`.
pub fn unrunTests(context: Context, args: []const [:0]const u8) !u8 {
    const split = splitAtDashes(args);
    const parsed = parseFlags(UnrunFlags, context, "toolsx unrun-tests", split.own);
    const built = try runBuild(context, try chooseStep(context, parsed.step), split.build);

    return @intFromBool(!try reportUnrun(context, built));
}

/// Runs the step of the project that compiles its test programs.
pub fn runBuild(context: Context, step: []const u8, extra: []const [:0]const u8) !zig_build.Result {
    const arena = context.init.arena.allocator();
    const io = context.init.io;
    const line = try std.fmt.allocPrint(arena, "toolsx: zig build {s}", .{step});
    try style.writeLabel(io, .stderr(), context.color.err, .note, line, "\n");

    var args: std.ArrayList([:0]const u8) = .empty;
    // The output of `zig` goes to a pipe here, so `zig` needs to be told.
    if (context.color.err != .no_color) try args.appendSlice(arena, &.{ "--color", "on" });
    try args.appendSlice(arena, extra);

    return zig_build.run(arena, context.init.gpa, io, context.zig, step, args.items);
}

/// Writes the tests that never run in the programs of `built`. Returns true when
/// there are none.
pub fn reportUnrun(context: Context, built: zig_build.Result) !bool {
    const arena = context.init.arena.allocator();
    const io = context.init.io;
    const paths = try sourceEntries(context);

    var buffer: [4096]u8 = undefined;
    var stdout = Io.File.stdout().writerStreaming(io, &buffer);
    const terminal: Io.Terminal = .{ .writer = &stdout.interface, .mode = context.color.out };
    const excluded = (try loadConfig(context)).project.excluded_paths;
    const passed = try unrun_tool.report(arena, context.init.gpa, io, terminal, built, paths, excluded);
    if (!built.passed) {
        try style.print(terminal, .warning, "note:", .{});
        try stdout.interface.writeAll(" zig build failed, so this result can be incomplete.\n");
    }
    try stdout.interface.flush();

    return passed;
}

/// `toolsx mutate`. The flags are those of the tool.
pub fn mutate(
    /// The process.
    context: Context,
    /// The flags.
    args: []const [:0]const u8,
    /// Whether a person or `check` runs it.
    caller: config_file.Caller,
    /// A `zig build` run that the caller has. Null when there is none.
    built: ?zig_build.Result,
) !u8 {
    const arena = context.init.arena.allocator();
    const io = context.init.io;
    if (hasHelp(args)) {
        try style.writeUsage(io, .stdout(), context.color.out, mutate_tool.usage);

        return 0;
    }

    const argv = try std.mem.concat(arena, [:0]const u8, &.{ &.{"toolsx mutate"}, args });
    var options = try mutate_tool.parseOptions(arena, io, argv, caller);
    // The paths of the flags are relative to the project.
    if (!std.mem.eql(u8, options.dir, ".")) {
        try std.process.setCurrentPath(io, options.dir);
        options.dir = ".";
    }
    try requireProject(io);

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
    const found = try findModules(context, options.root, options.test_step, built) orelse return;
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
) !?[]const zig_build.Module {
    const arena = context.init.arena.allocator();
    const command = try findCommand(context, root, step, built) orelse return null;

    return try zig_build.modules(arena, command.argv);
}

/// The test compile of the project whose root is `root`. Without `known`, it runs
/// `step`.
fn findCommand(context: Context, root: []const u8, step: []const u8, known: ?zig_build.Result) !?zig_build.Command {
    const arena = context.init.arena.allocator();
    const io = context.init.io;
    const wanted = Io.Dir.cwd().realPathFileAlloc(io, root, arena) catch return null;
    const built = known orelse try runBuild(context, step, &.{});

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
const DocsFlags = struct {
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
pub fn docs(context: Context, args: []const [:0]const u8) !u8 {
    const parsed = parseFlags(DocsFlags, context, "toolsx docs", args);
    const arena = context.init.arena.allocator();
    const io = context.init.io;
    const manifest = try project.readManifest(arena, io);
    const config = try loadConfig(context);
    const root = parsed.positional.root orelse config.project.root_source_file orelse
        try project.defaultRoot(arena, io, manifest) orelse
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

/// Builds the API pages of `root`. It tries the root alone first, then with the
/// modules of the project. Returns false, after the errors, when Zig cannot.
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
    for (parsed.module) |module| try argv.append(arena, try std.fmt.allocPrint(arena, "-M{s}", .{module}));
    const emit = try std.fmt.allocPrint(arena, "-femit-docs={s}", .{docs_directory});
    try argv.appendSlice(arena, &.{ "--name", name, emit, "-fno-emit-bin", "--cache-dir", ".zig-cache" });

    const alone = try compile(context, argv.items, null);
    if (alone.len == 0) return true;
    if (parsed.module.len > 0) return fail(io, alone);
    const command = try findCommand(context, root, try chooseStep(context, parsed.step), null) orelse return fail(io, alone);
    const copy = try zig_build.docsArgs(arena, command.argv, name, docs_directory);
    const errors = try compile(context, copy, command.cwd);
    if (errors.len == 0) return true;

    return fail(io, errors);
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
