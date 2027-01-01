//! One call of `toolsx bench`: it prepares the programs, measures them, then
//! writes the report, the JSON file and the history.

const std = @import("std");
const builtin = @import("builtin");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const bench = @import("bench.zig");
const build_times = @import("build_times.zig");
const functions = @import("functions.zig");
const log = @import("log.zig");
const report = @import("report.zig");
const revisions = @import("revisions.zig");
const Progress = @import("progress.zig").Progress;
const style = @import("../style.zig");
const zig_build = @import("../zig_build.zig");

/// Where the programs of the function benchmarks are built.
const functions_directory = ".zig-cache/toolsx/bench/functions";

/// What to measure.
pub const Subject = union(enum) {
    /// Commands of the command line.
    commands: []const bench.Target,
    /// The benchmarks of `toolsx.zon`. The build command runs before them.
    configured: []const bench.Target,
    functions: Functions,
    /// The build of the project.
    build,
};

/// What the function benchmarks need.
pub const Functions = struct {
    files: []const []const u8,
    /// A test compile of the project, for its modules.
    command: ?zig_build.Command,
    package_name: ?[]const u8,
    /// Only the benchmarks with this text in the name.
    filter: ?[]const u8,
};

/// One call.
pub const Request = struct {
    subject: Subject,
    options: bench.Options,
    zig: []const u8,
    /// The commit to compare with.
    since: ?[]const u8 = null,
    /// Ask the user for the commit to compare with.
    pick: bool = false,
    build_command: []const []const u8,
    /// Null writes no history.
    history_path: ?[]const u8,
    /// The file of `--json`.
    json_path: ?[]const u8 = null,
    /// True when the project has a `build.zig`.
    has_build_file: bool,
    /// The directory of the user, from the root of the project.
    from: []const u8,
};

/// The id that a user knows a commit by: the change id of jj, else the short id.
fn label(commit: @import("stdx").vcs.Commit) []const u8 {
    return commit.change_id orelse commit.short_id;
}

const Session = struct {
    init: std.process.Init,
    request: Request,
    color: style.Modes,
    phases: std.ArrayList(log.PhaseTime) = .empty,
    phase_start: Io.Timestamp = .zero,
    progress: ?Progress = null,

    /// Shows what runs, and keeps its time.
    fn begin(session: *Session, current: @import("progress.zig").Current) !void {
        const init = session.init;
        session.phase_start = .now(init.io, .awake);
        session.progress = try .init(init.arena.allocator(), init.io, session.color.err, 0, null, false);
        session.progress.?.startDrawing();
        try session.progress.?.started(current);
    }

    fn end(session: *Session, name: []const u8) !void {
        if (session.progress) |*progress| progress.stop();
        session.progress = null;
        const time = session.phase_start.durationTo(.now(session.init.io, .awake));
        const ns: u64 = @intCast(@max(time.nanoseconds, 0));
        try session.phases.append(session.init.arena.allocator(), .{ .name = name, .ns = ns });
    }

    fn stopLine(session: *Session) void {
        if (session.progress) |*progress| progress.stop();
        session.progress = null;
    }

    fn copyCommit(session: *Session) !?revisions.Tree {
        const arena = session.init.arena.allocator();
        const io = session.init.io;
        const request = session.request;
        var revision = request.since;
        if (request.pick) revision = try revisions.pick(arena, io, session.color.err);
        const wanted = revision orelse return null;
        try session.begin(.{ .phase = .export_files, .name = wanted });
        defer session.stopLine();
        const tree = try revisions.checkout(arena, io, wanted);
        try session.end("export");

        return tree;
    }

    fn buildIn(session: *Session, directory: ?[]const u8, name: []const u8) !void {
        const files = if (directory == null) "current files" else "old files";
        try session.begin(.{ .phase = .build, .name = files });
        // A task that still draws would keep the program from its end.
        defer session.stopLine();
        _ = try build_times.run(session.init.gpa, session.init.io, session.request.build_command, directory);
        try session.end(name);
    }

    /// Builds the programs, adds those of the old commit, and measures all.
    fn measurePrograms(session: *Session, targets: []const bench.Target, configured: bool) ![]const bench.Measured {
        const arena = session.init.arena.allocator();
        const request = session.request;
        const tree = try session.copyCommit();
        const builds = request.has_build_file and (configured or tree != null);
        if (builds) try session.buildIn(null, "build");

        var all: std.ArrayList(bench.Target) = .empty;
        try all.appendSlice(arena, targets);
        if (tree) |old| {
            if (request.has_build_file) try session.buildIn(old.path, "build old");
            const directory = if (configured) old.path else try std.fs.path.join(arena, &.{ old.path, request.from });
            for (targets, 0..) |target, index| {
                const name = try std.fmt.allocPrint(arena, "{s} at {s}", .{ target.name, label(old.commit) });
                all.items[index].baseline = all.items.len;
                try all.append(arena, .{ .name = name, .argv = target.argv, .directory = directory });
            }
        }

        return bench.programs(session.init, all.items, request.options, session.color.err);
    }

    fn compile(session: *Session, wanted: Functions, files: []const []const u8, tree: ?[]const u8) ![]const u8 {
        const init = session.init;
        const name = if (tree == null) "benchmarks" else "old benchmarks";
        const work = if (tree == null) functions_directory ++ "/new" else functions_directory ++ "/old";
        try session.begin(.{ .phase = .compile, .name = name });
        // The errors of the compiler must not share a line with the progress.
        defer session.stopLine();
        const binary = functions.build(init.arena.allocator(), init.gpa, init.io, .{
            .zig = session.request.zig,
            .command = wanted.command,
            .package_name = wanted.package_name,
            .work = work,
            .tree = tree,
        }, files) catch |err| {
            if (err != error.CompileFailed or tree != null) return err;

            return error.Reported;
        };
        try session.end(name);

        return binary;
    }

    /// Writes the current benchmark files over the old ones, so that both sides
    /// run the same benchmarks.
    fn copyBenchFiles(session: *Session, files: []const []const u8, tree: []const u8) !void {
        const arena = session.init.arena.allocator();
        const io = session.init.io;
        const cwd = Io.Dir.cwd();
        for (files) |path| {
            const data = try cwd.readFileAlloc(io, path, arena, .limited(16 * 1024 * 1024));
            const target = try std.fs.path.join(arena, &.{ tree, path });
            try cwd.createDirPath(io, std.fs.path.dirname(target).?);
            try cwd.writeFile(io, .{ .sub_path = target, .data = data });
        }
    }

    fn selected(session: *Session, wanted: Functions, binary: []const u8) ![]const functions.Case {
        const arena = session.init.arena.allocator();
        const all = try functions.list(arena, session.init.gpa, session.init.io, binary, functions_directory ++ "/new");
        const filter = wanted.filter orelse return all;
        var found: std.ArrayList(functions.Case) = .empty;
        for (all) |case| {
            const name = try functions.displayName(arena, case);
            if (std.mem.find(u8, name, filter) != null) try found.append(arena, case);
        }

        return found.items;
    }

    fn measureFunctions(session: *Session, wanted: Functions) ![]const bench.Measured {
        const arena = session.init.arena.allocator();
        const tree = try session.copyCommit();
        const binary = try session.compile(wanted, wanted.files, null);
        var old_binary: ?[]const u8 = null;
        if (tree) |old| {
            try session.copyBenchFiles(wanted.files, old.path);
            old_binary = session.compile(wanted, wanted.files, old.path) catch |err| failed: {
                if (err != error.CompileFailed) return err;
                std.log.warn("the benchmarks do not compile with {s}, so there is no comparison", .{label(old.commit)});
                break :failed null;
            };
        }
        const cases = try session.selected(wanted, binary);
        if (cases.len == 0) {
            std.log.err("no benchmark has that name", .{});

            return error.Reported;
        }

        var results: std.ArrayList(bench.Measured) = .empty;
        var progress: Progress = try .init(arena, session.init.io, session.color.err, 0, cases.len, false);
        progress.startDrawing();
        defer progress.stop();
        const start: Io.Timestamp = .now(session.init.io, .awake);
        for (cases, 1..) |case, number| {
            const name = try functions.displayName(arena, case);
            try progress.started(.{ .phase = .measure, .name = name, .run_number = @intCast(number), .run_count = @intCast(cases.len) });
            try session.measureCase(&results, binary, old_binary, case, tree);
            progress.done_count += 1;
        }
        const time = start.durationTo(.now(session.init.io, .awake));
        try session.phases.append(arena, .{ .name = "measure", .ns = @intCast(@max(time.nanoseconds, 0)) });

        return results.items;
    }

    fn measureCase(
        session: *Session,
        results: *std.ArrayList(bench.Measured),
        binary: []const u8,
        old_binary: ?[]const u8,
        case: functions.Case,
        tree: ?revisions.Tree,
    ) !void {
        const arena = session.init.arena.allocator();
        const gpa = session.init.gpa;
        const io = session.init.io;
        const timeout = session.request.options.timeout;
        var baseline: ?usize = null;
        if (old_binary) |old| {
            var result = try functions.run(arena, gpa, io, old, functions_directory ++ "/old", case, timeout);
            result.name = try std.fmt.allocPrint(arena, "{s} at {s}", .{ result.name, label(tree.?.commit) });
            // A new benchmark has no old function, and this is not a failure.
            if (result.failure == null) {
                result.size = null;
                baseline = results.items.len;
                try results.append(arena, result);
            }
        }
        var result = try functions.run(arena, gpa, io, binary, functions_directory ++ "/new", case, timeout);
        result.baseline = baseline;
        try results.append(arena, result);
    }

    fn measureBuild(session: *Session) !log.Build {
        const init = session.init;
        try session.begin(.{ .phase = .build, .name = "empty cache, then no change" });
        defer session.stopLine();
        const command = session.request.build_command;
        const built = try build_times.measure(init.arena.allocator(), init.gpa, init.io, command);
        try session.end("build");

        return built;
    }
};

fn writeBuild(writer: *Io.Writer, built: log.Build) !void {
    try writer.writeAll("build\n  empty cache  ");
    try report.writeTime(writer, @floatFromInt(built.cold_ns));
    try writer.writeAll("\n  no change    ");
    try report.writeTime(writer, @floatFromInt(built.warm_ns));
    try writer.writeByte('\n');
    for (built.programs) |program| {
        try writer.print("  {s}  {d:.2} MiB\n", .{ program.name, @as(f64, @floatFromInt(program.bytes)) / (1024 * 1024) });
    }
    try writer.writeByte('\n');
}

/// Writes the report, then the files.
fn publish(session: *Session, results: []const bench.Measured, built: ?log.Build, started: Io.Timestamp) !void {
    const arena = session.init.arena.allocator();
    const io = session.init.io;
    const request = session.request;
    var buffer: [4096]u8 = undefined;
    var stdout = Io.File.stdout().writerStreaming(io, &buffer);
    const terminal: Io.Terminal = .{ .writer = &stdout.interface, .mode = session.color.out };
    if (built) |found| try writeBuild(&stdout.interface, found);
    const programs = request.subject == .commands or request.subject == .configured;
    try report.write(arena, terminal, results, .{
        .histogram = try Io.File.stdout().isTty(io),
        .compare_fastest = programs and request.since == null and !request.pick,
    });
    var total: u64 = 0;
    for (session.phases.items) |phase| {
        try stdout.interface.print("{s} ", .{phase.name});
        try report.writeTime(&stdout.interface, @floatFromInt(phase.ns));
        try stdout.interface.writeAll(", ");
        total += phase.ns;
    }
    const time = started.durationTo(.now(io, .real));
    try stdout.interface.writeAll("total ");
    try report.writeTime(&stdout.interface, @floatFromInt(@max(time.nanoseconds, 0)));
    try stdout.interface.writeByte('\n');
    try stdout.interface.flush();
    try writeFiles(session, results, built, started);
}

fn zigVersion(session: *Session) ![]const u8 {
    const arena = session.init.arena.allocator();
    const output = try std.process.run(session.init.gpa, session.init.io, .{ .argv = &.{ session.request.zig, "version" } });
    defer session.init.gpa.free(output.stdout);
    defer session.init.gpa.free(output.stderr);

    return arena.dupe(u8, std.mem.trim(u8, output.stdout, " \r\n"));
}

fn writeFiles(session: *Session, results: []const bench.Measured, built: ?log.Build, started: Io.Timestamp) !void {
    const arena = session.init.arena.allocator();
    const io = session.init.io;
    const request = session.request;
    if (request.json_path == null and request.history_path == null) return;
    const record: log.Run = .{
        .machine = .current(try zigVersion(session)),
        .time = started,
        .commit = revisions.current(arena, io),
        .seed = request.options.seed,
        .phases = session.phases.items,
        .build = built,
    };
    if (request.json_path) |path| {
        var text: Io.Writer.Allocating = .init(arena);
        try log.write(arena, &text.writer, record, results, true);
        try Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = text.written() });
    }
    const history = request.history_path orelse return;
    if (try log.append(arena, io, history, record, results)) {
        try style.writeLabel(io, .stderr(), session.color.err, .warning, "warning:", " the last run in the history " ++
            "was on a different computer or compiler, so do not compare the times\n");
    }
}

/// Runs a request. Returns 1 when a benchmark failed.
pub fn run(init: std.process.Init, request: Request, color: style.Modes) !u8 {
    if (comptime !(builtin.os.tag == .linux or builtin.os.tag.isDarwin())) {
        std.log.err("bench runs on macOS and Linux only", .{});

        return error.Reported;
    } else {
        return runSupported(init, request, color);
    }
}

fn runSupported(init: std.process.Init, request: Request, color: style.Modes) !u8 {
    var session: Session = .{ .init = init, .request = request, .color = color };
    const started: Io.Timestamp = .now(init.io, .real);
    var built: ?log.Build = null;
    const results: []const bench.Measured = switch (request.subject) {
        .commands => |targets| try session.measurePrograms(targets, false),
        .configured => |targets| try session.measurePrograms(targets, true),
        .functions => |wanted| try session.measureFunctions(wanted),
        .build => none: {
            built = try session.measureBuild();
            break :none &.{};
        },
    };
    try publish(&session, results, built, started);
    for (results) |result| {
        if (result.failure != null) return 1;
    }

    return 0;
}
