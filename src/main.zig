//! `toolsx` checks a Zig project: its format, lint rules, tests and the tests that
//! never run. It also runs mutation tests and serves the API pages. It runs in the
//! directory of the project, and the project needs no change.
//!
//! `toolsx [-C <dir>] [--zig=<path>] <command> [options]`. See README.md.

const std = @import("std");
const Io = std.Io;
const check = @import("check.zig");
const commands = @import("commands.zig");
const style = @import("style.zig");

const usage =
    \\usage: toolsx [-C <dir>] [--zig=<path>] <command> [options]
    \\
    \\commands:
    \\  check [check...]   run fmt-check, lint, test and unrun-tests, or those given
    \\  fmt-check          fail when a file does not have the format of `zig fmt`
    \\  lint [path...]     check the source against toolsx.zon, or the default rules
    \\  unrun-tests        fail when a test never runs
    \\  mutate [root.zig]  run mutation tests
    \\  docs [root.zig]    build the API pages, serve them and open them
    \\  init               make toolsx.zon with each setting
    \\
    \\options:
    \\  -C <dir>           run in this directory
    \\  --zig=<path>       the compiler (default: zig)
    \\
    \\`toolsx <command> --help` shows the options of a command.
    \\NO_COLOR=1 turns colour off. CLICOLOR_FORCE=1 keeps it in a pipe.
    \\
;

const Command = enum { check, @"fmt-check", lint, @"unrun-tests", mutate, docs, init, help };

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
    const context: commands.Context = .{ .init = init, .zig = zig, .color = color };
    const rest = args[index + 1 ..];

    return run(context, chosen, rest) catch |err| {
        // The command wrote the message.
        if (err == error.Reported) return 1;

        return err;
    };
}

/// Runs a command with its arguments. Returns the exit code.
fn run(context: commands.Context, command: Command, args: []const [:0]const u8) !u8 {
    // `mutate` checks the directory of its `--dir` flag itself.
    const asks_help = commands.hasHelp(commands.splitAtDashes(args).own);
    if (command != .help and command != .mutate and !asks_help) try commands.requireProject(context.init.io);

    switch (command) {
        .check => return check.run(context, args),
        .@"fmt-check" => return commands.fmtCheck(context, args),
        .lint => return commands.lint(context, args, .standalone),
        .@"unrun-tests" => return commands.unrunTests(context, args),
        .mutate => return commands.mutate(context, args, .standalone, null),
        .docs => return commands.docs(context, args),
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
    _ = @import("check.zig");
    _ = @import("style.zig");
    _ = @import("commands.zig");
    _ = @import("config.zig");
    _ = @import("docs/docs.zig");
    _ = @import("lint/lint.zig");
    _ = @import("mutate/mutate.zig");
    _ = @import("project.zig");
    _ = @import("unrun_tests/unrun_tests.zig");
    _ = @import("zig_build.zig");
}
