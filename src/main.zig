//! `toolsx` checks a Zig project: its format, lint rules, tests and the tests that
//! never run. It also runs mutation tests and serves the API pages. It runs in the
//! directory of the project, and the project needs no change.
//!
//! `toolsx [-C <dir>] [--zig=<path>] <command> [options]`. See README.md.

const std = @import("std");
const Io = std.Io;
const stdx_flags = @import("stdx").flags;
const check = @import("check.zig");
const handlers = @import("commands.zig");
const mutate = @import("mutate/mutate.zig");
const project = @import("project.zig");
const style = @import("style.zig");

/// The whole command line. The flags before the command apply to each command.
const Args = struct {
    zig: []const u8 = "zig",
    command: Command,

    pub const about =
        \\Checks a Zig project. It runs on the project of this directory, or of the
        \\nearest one above it with a build.zig or a build.zig.zon.
        \\
        \\-C <dir> before the command starts in that directory.
        \\NO_COLOR=1 turns colour off. CLICOLOR_FORCE=1 keeps it in a pipe.
    ;

    pub const flags = .{
        .zig = Flag{ .help = "The compiler" },
    };
};

const Command = union(enum) {
    check: check.CheckFlags,
    lint: handlers.LintFlags,
    tests: handlers.TestsFlags,
    mutate: mutate.Flags,
    bench: handlers.BenchFlags,
    trace: handlers.TraceFlags,
    docs: handlers.DocsFlags,
    callgraph: handlers.CallgraphFlags,
    init,

    pub const commands = .{
        .check = Info{ .help = "Run lint and tests, or the checks given" },
        .lint = Info{ .help = "Check the source against toolsx.zon, or the default rules" },
        .tests = Info{ .help = "Run the tests, and fail when one never runs" },
        .mutate = Info{ .help = "Run mutation tests" },
        .bench = Info{ .help = "Run programs many times and show their times" },
        .trace = Info{ .help = "Show the time of each span of a trace file" },
        .docs = Info{ .help = "Build the API pages, serve them and open them, or check the doc comments" },
        .callgraph = Info{ .help = "Show who calls what, and what is recursive" },
        .init = Info{ .help = "Make toolsx.zon with each setting" },
    };
};

const Flag = stdx_flags.Flag;
const Info = stdx_flags.CommandInfo;

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const all = try init.minimal.args.toSlice(arena);
    var args = all[@min(all.len, 1)..];

    // `stdx.flags` needs `=` before a value, and this flag has its usual form.
    while (args.len >= 2 and std.mem.eql(u8, args[0], "-C")) : (args = args[2..]) {
        std.process.setCurrentPath(io, args[1]) catch |err|
            std.process.fatal("cannot use {s}: {t}", .{ args[1], err });
    }

    const color = try style.Modes.detect(io, init.environ_map);
    const split = splitForBuild(args);
    const parsed = try parseArgs(arena, io, color, split.own);
    var context: handlers.Context = .{ .init = init, .zig = parsed.zig, .color = color };
    try enterProject(&context);

    return run(context, parsed.command, split.build) catch |err| {
        // The command wrote the message.
        if (err == error.Reported) return 1;

        return err;
    };
}

/// For a command that runs `zig build`, the arguments after `--` go to it. Each
/// other command reads them itself.
fn splitForBuild(args: []const [:0]const u8) handlers.Split {
    for (args) |arg| {
        if (std.mem.startsWith(u8, arg, "-")) continue;
        for ([_][]const u8{ "check", "tests", "callgraph" }) |name| {
            if (std.mem.eql(u8, arg, name)) return handlers.splitAtDashes(args);
        }
        break;
    }

    return .{ .own = args, .build = &.{} };
}

/// Parses the command line. For `--help` or a wrong argument, it writes the text
/// and ends the process.
fn parseArgs(arena: std.mem.Allocator, io: Io, color: style.Modes, args: []const [:0]const u8) !Args {
    var output: Io.Writer.Allocating = .init(arena);
    const options: stdx_flags.Options = .{ .program = "toolsx", .output = &output.writer };

    return stdx_flags.parseSlice(Args, arena, args, options) catch |err| {
        const failed = err != error.Help;
        const file: Io.File = if (failed) .stderr() else .stdout();
        // A shell reads the completion file, so it has no colour.
        const plain = args.len == 1 and std.mem.startsWith(u8, args[0], "--completions");
        const mode: Io.Terminal.Mode = if (plain) .no_color else if (failed) color.err else color.out;
        try style.writeUsage(io, file, mode, output.written());
        std.process.exit(if (failed) 2 else 0);
    };
}

/// Goes to the root of the project, as `zig build` does, and keeps where the user
/// was. Without a project, it stays.
fn enterProject(context: *handlers.Context) !void {
    const arena = context.init.arena.allocator();
    const io = context.init.io;
    const start = try Io.Dir.cwd().realPathFileAlloc(io, ".", arena);
    const root = try project.findRoot(io, start) orelse return;
    if (root.len == start.len) return;

    context.from = std.mem.trimStart(u8, start[root.len..], "/");
    try std.process.setCurrentPath(io, root);
    context.zig = try project.fromStart(arena, io, context.from, context.zig);
}

/// Runs a command. Returns the exit code.
fn run(context: handlers.Context, command: Command, build: []const [:0]const u8) !u8 {
    switch (command) {
        .check => |parsed| return check.run(context, parsed, build),
        .lint => |parsed| return handlers.lint(context, parsed, .standalone),
        .tests => |parsed| return handlers.testsCommand(context, parsed, build),
        .mutate => |parsed| return handlers.mutate(context, parsed, .standalone, null),
        .bench => |parsed| return handlers.bench(context, parsed),
        .trace => |parsed| return handlers.trace(context, parsed),
        .docs => |parsed| return handlers.docs(context, parsed),
        .callgraph => |parsed| return handlers.callgraph(context, parsed, build),
        .init => return handlers.initConfig(context),
    }
}

test {
    _ = @import("bench/bench.zig");
    _ = @import("callgraph/air.zig");
    _ = @import("callgraph/callgraph.zig");
    _ = @import("callgraph/formats.zig");
    _ = @import("callgraph/graph.zig");
    _ = @import("callgraph/report.zig");
    _ = @import("callgraph/setup.zig");
    _ = @import("callgraph/unused.zig");
    _ = @import("check.zig");
    _ = @import("style.zig");
    _ = @import("commands.zig");
    _ = @import("config.zig");
    _ = @import("docs/check.zig");
    _ = @import("docs/docs.zig");
    _ = @import("lint/lint.zig");
    _ = @import("mutate/mutate.zig");
    _ = @import("project.zig");
    _ = @import("trace/trace.zig");
    _ = @import("tests/tests.zig");
    _ = @import("zig_build.zig");
}
