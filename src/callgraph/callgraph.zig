//! Gets the graph of a project: it runs `zig build`, compiles each program again
//! with the patched compiler, and joins their graphs.

const std = @import("std");
const stdx = @import("stdx");
const builtin = @import("builtin");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const zig_build = @import("../zig_build.zig");
const air = @import("air.zig");
const graph = @import("graph.zig");
const project = @import("../project.zig");
const unused = @import("unused.zig");

/// The largest AIR of one program that the tool reads.
const air_bytes_max: stdx.mem.ByteSize = .gib(1);
/// The longest time that one compile with the patched compiler can take. A
/// healthy one takes seconds.
const compile_seconds_max = 600;

/// What `collect` gives.
pub const Collected = struct {
    /// The joined graph of the programs.
    program: air.Program,
    /// The steps that failed. Then the graph can miss functions and calls.
    failed_steps: []const []const u8,
};

/// The environment variable that gives the patched compiler.
pub const compiler_variable = "TOOLSX_ZIG_AIR";

/// The patched compiler that this run gives, from `--compiler` or else from
/// `compiler_variable`. Null when neither gives one. An empty variable counts
/// as not set.
pub fn compilerOfRun(flag: ?[]const u8, variable: ?[]const u8) ?[]const u8 {
    if (flag) |path| return path;
    const path = variable orelse return null;

    return if (path.len == 0) null else path;
}

/// What `collect` needs.
pub const Settings = struct {
    /// The compiler of the project.
    zig: []const u8,
    /// The compiler with `zig.patch`.
    compiler: []const u8,
    /// The `zig build` steps to read.
    steps: []const []const u8,
    /// More arguments for `zig build`.
    extra: []const [:0]const u8 = &.{},
    /// Shows which part runs.
    progress: std.Progress.Node = .none,
};

pub const CollectError = error{
    /// The tool wrote the reason.
    Reported,
};

/// The joined graph of each program of the steps. A `Source` of a file of the
/// project has no module, and its path is from the project directory.
pub fn collect(
    /// An arena, because the function frees nothing.
    arena: Allocator,
    /// The system interface.
    io: Io,
    /// The compilers and the steps.
    settings: Settings,
) !Collected {
    const environment = try output(arena, io, &.{ settings.zig, "env" });
    const env = try readEnv(arena, environment) orelse
        return fail("`zig env` gives no lib_dir and version", .{});
    const lib_dir = env.lib_dir;
    try checkVersion(arena, io, settings.compiler, env.version);

    var programs: std.ArrayList(air.Program) = .empty;
    var done: std.StringHashMapUnmanaged(void) = .empty;
    var failed: std.ArrayList([]const u8) = .empty;
    for (settings.steps) |step| {
        const building = settings.progress.start(try std.fmt.allocPrint(arena, "zig build {s}", .{step}), 0);
        defer building.end();
        const built = try zig_build.run(arena, arena, io, settings.zig, step, settings.extra, .each);
        // The build has said why.
        if (!built.configured) return error.Reported;
        if (!built.passed) try failed.append(arena, step);
        for (built.commands) |command| {
            const modules = try zig_build.modules(arena, command.argv);
            if (!isOfProject(modules, lib_dir)) continue;
            // Two steps can compile the same program.
            const key = try std.mem.join(arena, "\x00", command.argv);
            if ((try done.getOrPut(arena, key)).found_existing) continue;

            const compiling = building.start("read a program with the patched compiler", 0);
            defer compiling.end();
            const program = try compile(arena, io, settings.compiler, lib_dir, command);
            try programs.append(arena, try locate(arena, io, program, command.cwd, modules));
        }
    }
    if (programs.items.len == 0) return fail("the steps compile no Zig program", .{});

    return .{ .program = try graph.join(arena, programs.items), .failed_steps = failed.items };
}

/// The nodes that a report of the project shows: the declarations of its own
/// files, without those in `excluded` and the dependencies. The result has one
/// item for each node.
pub fn ofProject(
    /// An arena, because the function frees nothing.
    arena: Allocator,
    /// A program that `collect` gave.
    program: air.Program,
    /// The `excluded_paths` of the project.
    excluded: []const []const u8,
) Allocator.Error![]const bool {
    const shown = try arena.alloc(bool, program.nodes.len);
    var modules: std.StringHashMapUnmanaged(void) = .empty;
    for (program.nodes, shown) |node, *is_shown| {
        const source = node.source orelse {
            is_shown.* = false;
            continue;
        };
        // A file with no module is in the directory of its module.
        const outside = source.module.len > 0 or std.mem.startsWith(u8, source.file, "..");
        is_shown.* = !outside and !project.isExcluded(source.file, excluded);
        if (is_shown.*) try modules.put(arena, moduleOf(node.name), {});
    }
    // A function with no body has only its name to say where it is from. The root
    // module of a test is also that of the test runner of std, so a function of
    // the project must also use it.
    for (program.edges) |edge| {
        const to = @backingInt(edge.to);
        if (program.nodes[to].source != null or !shown[@backingInt(edge.from)]) continue;
        shown[to] = modules.contains(moduleOf(program.nodes[to].name));
    }

    return shown;
}

fn moduleOf(name: []const u8) []const u8 {
    return name[0 .. std.mem.findScalar(u8, name, '/') orelse name.len];
}

/// The largest source file that the tool reads.
const source_bytes_max: stdx.mem.ByteSize = .mib(16);

/// The `.zig` files of `entries`, without those in `excluded` and `build.zig`,
/// which runs only in the build.
pub fn readSources(
    /// An arena, because the function frees nothing.
    arena: Allocator,
    /// Reads the files.
    io: Io,
    /// The directories and files of the project.
    entries: []const []const u8,
    /// The `excluded_paths` of the project.
    excluded: []const []const u8,
) ![]const unused.File {
    var paths: std.StringArrayHashMapUnmanaged(void) = .empty;
    for (entries) |entry| {
        if (std.mem.endsWith(u8, entry, ".zig")) {
            try paths.put(arena, entry, {});
            continue;
        }
        var directory = try Io.Dir.cwd().openDir(io, entry, .{ .iterate = true });
        defer directory.close(io);
        var walker = try directory.walk(arena);
        defer walker.deinit();

        while (try walker.next(io)) |found| {
            if (found.kind != .file or !std.mem.endsWith(u8, found.path, ".zig")) continue;
            const path = if (std.mem.eql(u8, entry, "."))
                try arena.dupe(u8, found.path)
            else
                try std.fs.path.join(arena, &.{ entry, found.path });
            try paths.put(arena, path, {});
        }
    }

    var files: std.ArrayList(unused.File) = .empty;
    for (paths.keys()) |path| {
        if (std.mem.eql(u8, path, "build.zig") or project.isExcluded(path, excluded)) continue;
        const limit: Io.Limit = .limited64(source_bytes_max.bytes);
        const text = try Io.Dir.cwd().readFileAllocOptions(io, path, arena, limit, .of(u8), 0);
        try files.append(arena, .{ .path = path, .text = text });
    }

    return files.items;
}

/// Compiles one program with the patched compiler, and reads its AIR.
fn compile(
    arena: Allocator,
    io: Io,
    compiler: []const u8,
    lib_dir: []const u8,
    command: zig_build.Command,
) !air.Program {
    const argv = try airArgs(arena, command.argv, compiler, lib_dir, builtin.cpu.arch);
    const result = try stdx.os.run(arena, io, argv, .{
        .cwd = command.cwd,
        .stdout = .ignore,
        .capture_size_max = air_bytes_max,
        .timeout = .fromSeconds(compile_seconds_max),
    });
    if (result.status == .timed_out) {
        return fail("the patched compiler ran for more than {d} s and was stopped", .{compile_seconds_max});
    }
    if (!result.ok()) {
        try writeErrors(io, result.stderr);

        return fail("the patched compiler cannot compile a program. Its errors are above", .{});
    }
    const program = air.parse(arena, result.stderr) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        error.MissingSource => return fail("{s} does not have the patch of callgraph", .{compiler}),
        error.OldPatch => return fail(
            "{s} has an older patch of callgraph. Build it again with `toolsx callgraph --setup`",
            .{compiler},
        ),
        error.BadSource, error.Truncated => return fail("cannot read the AIR: {t}", .{err}),
    };
    // A compiler without debug extensions accepts the flag and writes nothing.
    if (program.nodes.len == 0) return fail("{s} writes no AIR", .{compiler});

    return program;
}

fn checkVersion(arena: Allocator, io: Io, compiler: []const u8, wanted: []const u8) !void {
    const text = try output(arena, io, &.{ compiler, "version" });
    const found = std.mem.trimEnd(u8, text, "\r\n");
    if (std.mem.eql(u8, found, wanted)) return;

    return fail("{s} is Zig {s}, but the project uses {s}", .{ compiler, found, wanted });
}

/// The standard output of a program that must pass.
fn output(arena: Allocator, io: Io, argv: []const []const u8) ![]const u8 {
    const result = std.process.run(arena, io, .{ .argv = argv }) catch |err|
        return fail("cannot run {s}: {t}", .{ argv[0], err });
    if (result.term != .exited or result.term.exited != 0) {
        return fail("`{s} {s}` failed", .{ argv[0], argv[1] });
    }

    return result.stdout;
}

fn fail(comptime format: []const u8, args: anytype) CollectError {
    std.log.err(format, args);

    return error.Reported;
}

/// The lines of compile errors. The AIR around them is too large to show.
fn writeErrors(io: Io, text: []const u8) !void {
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        if (std.mem.find(u8, line, "error: ") == null or std.mem.startsWith(u8, line, " ")) continue;
        try Io.File.stderr().writeStreamingAll(io, line);
        try Io.File.stderr().writeStreamingAll(io, "\n");
    }
}

/// The values of `zig env` that the tool uses.
pub const Env = struct { lib_dir: []const u8, version: []const u8 };

/// Reads the output of `zig env`. Null when it does not have the values.
pub fn readEnv(
    /// An arena, because the function frees nothing.
    arena: Allocator,
    text: []const u8,
) Allocator.Error!?Env {
    const parsed = stdx.zon.parse(Env, arena, text, .{ .ignore_unknown_fields = true }) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;

        return null;
    };

    return parsed.value;
}

/// False for the programs that `zig build` compiles for itself, such as the one
/// that runs `build.zig`.
pub fn isOfProject(modules: []const zig_build.Module, lib_dir: []const u8) bool {
    for (modules) |module| {
        // The program that reads `build.zig` has it as this module.
        if (std.mem.eql(u8, module.name, "@build")) return false;
        const path = module.path orelse continue;
        if (std.mem.eql(u8, module.name, "root") and std.mem.startsWith(u8, path, lib_dir)) return false;
    }

    return modules.len > 0;
}

/// The arguments that make the patched compiler write the AIR of a compile
/// command. The build is a Debug build that writes no program.
pub fn airArgs(
    /// Memory for the result.
    arena: Allocator,
    /// The arguments of the compile command.
    argv: []const []const u8,
    /// The patched compiler.
    compiler: []const u8,
    /// The `lib` directory of the compiler of the project.
    lib_dir: []const u8,
    /// The processor of this computer, for a command with no `-target`.
    host: std.Target.Cpu.Arch,
) Allocator.Error![]const []const u8 {
    var copy: std.ArrayList([]const u8) = .empty;
    try copy.appendSlice(arena, &.{ compiler, argv[1] });
    var is_x86 = host == .x86_64;
    var index: usize = 2;
    while (index < argv.len) : (index += 1) {
        const arg = argv[index];
        switch (Rule.of(arg)) {
            // The flags for C end at `--`.
            .c_flags => while (index + 1 < argv.len and !std.mem.eql(u8, argv[index], "--")) {
                index += 1;
            },
            .drop_with_value => index += 1,
            // The optimize mode belongs to the module that comes after it.
            .optimize => try copy.append(arena, "-Odebug"),
            .drop => {},
            .keep => {
                if (std.mem.eql(u8, arg, "-target") and index + 1 < argv.len) {
                    is_x86 = std.mem.startsWith(u8, argv[index + 1], "x86_64");
                }
                try copy.append(arena, arg);
            },
        }
    }
    try copy.appendSlice(arena, &.{ "-fno-emit-bin", "--verbose-air", "--zig-lib-dir", lib_dir });
    // The x86_64 backend of Zig cannot do each call that a program can ask for.
    if (is_x86) try copy.append(arena, "-fllvm");

    return copy.items;
}

/// What the copy of a command does with an argument.
const Rule = enum {
    keep,
    drop,
    drop_with_value,
    optimize,
    c_flags,

    fn of(arg: []const u8) Rule {
        if (std.mem.eql(u8, arg, "-cflags")) return .c_flags;
        if (isOneOf(arg, &.{ "--zig-lib-dir", "--test-cmd", "-O" })) return .drop_with_value;
        if (std.mem.startsWith(u8, arg, "-O")) return .optimize;

        return if (isDropped(arg)) .drop else .keep;
    }
};

/// True for an argument that writes a file, talks to `zig build` or names a
/// source file of C. The patched compiler cannot compile C.
fn isDropped(arg: []const u8) bool {
    if (isOneOf(arg, &.{ "--listen=-", "--test-no-exec", "--test-cmd-bin", "-fllvm" })) return true;
    if (std.mem.startsWith(u8, arg, "-femit-") or std.mem.startsWith(u8, arg, "-fno-emit-")) return true;
    // A module can have a path with such an end.
    if (std.mem.startsWith(u8, arg, "-")) return false;
    const extension = std.fs.path.extension(arg);

    return isOneOf(extension, &.{ ".c", ".cc", ".cpp", ".cxx", ".m", ".mm", ".s", ".S" });
}

fn isOneOf(arg: []const u8, list: []const []const u8) bool {
    for (list) |item| {
        if (std.mem.eql(u8, arg, item)) return true;
    }

    return false;
}

/// `program`, with the path from the project directory for each file that is in
/// the directory of its module.
pub fn locate(
    /// Memory for the result.
    arena: Allocator,
    /// To see if a file is there.
    io: Io,
    /// The graph of one program.
    program: air.Program,
    /// The directory of the command. Null for the project directory.
    cwd: ?[]const u8,
    /// The modules of the command.
    modules: []const zig_build.Module,
) !air.Program {
    var directories: std.StringHashMapUnmanaged([]const u8) = .empty;
    for (modules) |module| {
        const path = module.path orelse continue;
        const full = try zig_build.inDirectory(arena, cwd, path);
        try directories.put(arena, module.name, std.fs.path.dirname(full) orelse ".");
    }

    const nodes = try arena.dupe(air.Node, program.nodes);
    for (nodes) |*node| {
        const source = node.source orelse continue;
        const directory = directories.get(source.module) orelse continue;
        const path = try std.fs.path.resolve(arena, &.{ directory, source.file });
        // A test program has the test runner of Zig in the module `root`.
        Io.Dir.cwd().access(io, path, .{}) catch continue;
        node.source = .{ .module = "", .file = path, .line = source.line };
    }

    return .{ .nodes = nodes, .edges = program.edges };
}

test {
    _ = @import("tests/callgraph_test.zig");
}
