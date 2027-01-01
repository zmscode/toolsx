//! `toolsx` checks a Zig project: its format, lint rules, tests and the tests that
//! never run. It also runs mutation tests and serves the API pages. It runs in the
//! directory of the project, and the project needs no change.
//!
//! `toolsx [-C <dir>] [--zig=<path>] <command> [options]`. See README.md.

const std = @import("std");
const Io = std.Io;
const check = @import("check.zig");
const commands = @import("commands.zig");
const project = @import("project.zig");
const style = @import("style.zig");

const usage =
    \\usage: toolsx [-C <dir>] [--zig=<path>] <command> [options]
    \\
    \\commands:
    \\  check [check...]   run lint and tests, or those given
    \\  lint [path...]     check the source against toolsx.zon, or the default rules
    \\  tests              run the tests, and fail when one never runs
    \\  mutate [root.zig]  run mutation tests
    \\  bench [command...] run programs many times and show their times
    \\  trace <file>       show the time of each span of a trace file
    \\  docs [root.zig]    build the API pages, serve them and open them
    \\  docs --check       check that the declarations have doc comments
    \\  callgraph          show who calls what, and what is recursive
    \\  init               make toolsx.zon with each setting
    \\
    \\options:
    \\  -C <dir>           start in this directory
    \\  --zig=<path>       the compiler (default: zig)
    \\
    \\It runs on the project of this directory, or of the nearest one above it with a
    \\build.zig or a build.zig.zon.
    \\
    \\`toolsx <command> --help` shows the options of a command.
    \\NO_COLOR=1 turns colour off. CLICOLOR_FORCE=1 keeps it in a pipe.
    \\
;

const Command = enum { check, lint, tests, mutate, bench, trace, docs, callgraph, init, help };

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);

    var zig: []const u8 = "zig";
    var index: usize = 1;
    while (index < args.len) : (index += 1) {
        const arg = args[index];
        if (std.mem.cutPrefix(u8, arg, "--zig=")) |path| {
            zig = path;
        } else if (std.mem.eql(u8, arg, "-C") and index + 1 < args.len) {
            index += 1;
            std.process.setCurrentPath(io, args[index]) catch |err|
                std.process.fatal("cannot use {s}: {t}", .{ args[index], err });
        } else break;
    }

    const color = try style.Modes.detect(io, init.environ_map);
    const command = if (index < args.len) parseCommand(args[index]) else null;
    const chosen = command orelse {
        try style.writeUsage(io, .stderr(), color.err, usage);

        return 2;
    };
    var context: commands.Context = .{ .init = init, .zig = zig, .color = color };
    try enterProject(&context);
    const rest = args[index + 1 ..];

    return run(context, chosen, rest) catch |err| {
        // The command wrote the message.
        if (err == error.Reported) return 1;

        return err;
    };
}

/// Goes to the root of the project, as `zig build` does, and keeps where the user
/// was. Without a project, it stays.
fn enterProject(context: *commands.Context) !void {
    const arena = context.init.arena.allocator();
    const io = context.init.io;
    const start = try Io.Dir.cwd().realPathFileAlloc(io, ".", arena);
    const root = try project.findRoot(io, start) orelse return;
    if (root.len == start.len) return;

    context.from = std.mem.trimStart(u8, start[root.len..], "/");
    try std.process.setCurrentPath(io, root);
    context.zig = try project.fromStart(arena, io, context.from, context.zig);
}

/// Runs a command with its arguments. Returns the exit code.
fn run(context: commands.Context, command: Command, args: []const [:0]const u8) !u8 {
    switch (command) {
        .check => return check.run(context, args),
        .lint => return commands.lint(context, args, .standalone),
        .tests => return commands.testsCommand(context, args),
        .mutate => return commands.mutate(context, args, .standalone, null),
        .bench => return commands.bench(context, args),
        .trace => return commands.trace(context, args),
        .docs => return commands.docs(context, args),
        .callgraph => return commands.callgraph(context, args),
        .init => return commands.initConfig(context, args),
        .help => try style.writeUsage(context.init.io, .stdout(), context.color.out, usage),
    }

    return 0;
}

fn parseCommand(text: []const u8) ?Command {
    if (std.mem.eql(u8, text, "--help") or std.mem.eql(u8, text, "-h")) return .help;

    return std.meta.stringToEnum(Command, text);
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
