//! `toolsx check`: it runs each check of the project, then says which ones failed.
//! `toolsx.zon` can give the list of checks.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const zon = @import("stdx").zon;
const commands = @import("commands.zig");
const style = @import("style.zig");
const zig_build = @import("zig_build.zig");

const config_name = "toolsx.zon";

/// The name of each check.
pub const Check = enum { @"fmt-check", lint, @"test", @"unrun-tests" };

/// The checks without a list, in order.
const all_checks = [_]Check{ .@"fmt-check", .lint, .@"test", .@"unrun-tests" };

/// The settings of `toolsx.zon`.
pub const Config = struct {
    /// The names of the checks. Empty means all of them.
    check: []const []const u8 = &.{},
    /// The `zig build` step that runs the tests.
    test_step: []const u8 = "test",
};

/// The flags of `toolsx check`.
const CheckFlags = struct {
    /// The `zig build` step that runs the tests, instead of the one in `toolsx.zon`.
    step: ?[]const u8 = null,
    positional: struct { checks: []const []const u8 = &.{} },

    pub const about = "Runs fmt-check, lint, test and unrun-tests, or only the checks given. " ++
        "Arguments after `--` go to `zig build`.";
};

/// Runs the checks. Returns 1 when one failed.
pub fn run(context: commands.Context, args: []const [:0]const u8) !u8 {
    const arena = context.init.arena.allocator();
    const io = context.init.io;
    const split = commands.splitAtDashes(args);
    const parsed = commands.parseFlags(CheckFlags, context, "toolsx check", split.own);
    const config = try readConfig(arena, io);
    const names = if (parsed.positional.checks.len > 0) parsed.positional.checks else config.check;
    var runner: Runner = .{
        .context = context,
        .step = parsed.step orelse config.test_step,
        .extra = split.build,
    };

    var failed: std.ArrayList([]const u8) = .empty;
    const checks = try chooseChecks(arena, names);
    for (checks) |check| {
        try report(context, .heading, "== {s} ==", .{@tagName(check)});
        if (!try runner.passes(check)) try failed.append(arena, @tagName(check));
    }
    if (failed.items.len == 0) {
        try report(context, .success, "check: {d} of {d} passed", .{ checks.len, checks.len });

        return 0;
    }
    try report(context, .failure, "check: failed: {s}", .{try std.mem.join(arena, ", ", failed.items)});

    return 1;
}

/// What the checks share: `test` and `unrun-tests` use one run of `zig build`.
const Runner = struct {
    context: commands.Context,
    step: []const u8,
    extra: []const [:0]const u8,
    built: ?zig_build.Result = null,

    fn passes(runner: *Runner, check: Check) !bool {
        switch (check) {
            .@"fmt-check" => return try commands.fmtCheck(runner.context, &.{}) == 0,
            .lint => return try commands.lint(runner.context, &.{}) == 0,
            .@"test" => return (try runner.build()).passed,
            .@"unrun-tests" => return commands.reportUnrun(runner.context, try runner.build()),
        }
    }

    fn build(runner: *Runner) !zig_build.Result {
        if (runner.built) |built| return built;
        const built = try commands.runBuild(runner.context, runner.step, runner.extra);
        runner.built = built;

        return built;
    }
};

fn readConfig(arena: Allocator, io: Io) !Config {
    var errors: Io.Writer.Allocating = .init(arena);
    const options: zon.ReadOptions = .{ .errors = &errors.writer };
    const parsed = zon.read(Config, arena, io, .cwd(), config_name, options) catch |err| {
        if (err == error.FileNotFound) return .{};
        if (err == error.ParseZon) std.process.fatal("{s}", .{errors.written()});

        return err;
    };

    return parsed.value;
}

/// The checks of `names`, or all of them for no names.
pub fn chooseChecks(arena: Allocator, names: []const []const u8) Allocator.Error![]const Check {
    if (names.len == 0) return &all_checks;

    const checks = try arena.alloc(Check, names.len);
    for (checks, names) |*check, name| {
        check.* = std.meta.stringToEnum(Check, name) orelse
            std.process.fatal("unknown check {s}. The checks are fmt-check, lint, test and unrun-tests.", .{name});
    }

    return checks;
}

fn report(context: commands.Context, role: style.Role, comptime format: []const u8, args: anytype) !void {
    var buffer: [512]u8 = undefined;
    var stderr = Io.File.stderr().writerStreaming(context.init.io, &buffer);
    try style.print(.{ .writer = &stderr.interface, .mode = context.color.err }, role, format, args);
    try stderr.interface.writeByte('\n');
    try stderr.interface.flush();
}

test {
    _ = @import("tests/check_test.zig");
}
