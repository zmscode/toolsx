//! `toolsx check`: it runs each check of the project, then says which ones failed.
//! The `.tools.check` section of `toolsx.zon` can give the list of checks.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const commands = @import("commands.zig");
const config_file = @import("config.zig");
const style = @import("style.zig");
const zig_build = @import("zig_build.zig");

/// The name of each check.
pub const Check = config_file.Check;

/// The checks without a list, in order.
const all_checks = [_]Check{ .lint, .tests };
/// The names that a flag can give.
const names_listed = "lint, tests, mutate and docs";

/// The flags of `toolsx check`.
const CheckFlags = struct {
    /// The `zig build` step that runs the tests, instead of the one in `toolsx.zon`.
    step: ?[]const u8 = null,
    positional: struct { checks: []const []const u8 = &.{} },

    pub const about = "Runs lint and tests, or the checks given, which can include mutate and docs. " ++
        "Arguments after `--` go to `zig build`.";
};

/// Runs the checks. Returns 1 when one failed.
pub fn run(context: commands.Context, args: []const [:0]const u8) !u8 {
    const arena = context.init.arena.allocator();
    const io = context.init.io;
    const split = commands.splitAtDashes(args);
    const parsed = commands.parseFlags(CheckFlags, context, "toolsx check", split.own);
    const config = try config_file.load(arena, io, .cwd(), null);
    var runner: Runner = .{
        .context = context,
        .step = parsed.step orelse config.project.test_step_name,
        .extra = split.build,
    };

    var failed: std.ArrayList([]const u8) = .empty;
    const given = parsed.positional.checks;
    const configured = config.tools.check.tools_to_run_in_order;
    const listed = if (given.len == 0 and configured.len > 0) configured else try chooseChecks(arena, given);
    const checks = try withoutRepeats(arena, listed);
    // A check that the user names must run. One of the default list can be skipped.
    const by_default = given.len == 0 and configured.len == 0;
    var skipped_count: usize = 0;
    for (checks) |check| {
        try report(context, .heading, "== {s} ==", .{@tagName(check)});
        if (by_default and check == .tests and !commands.hasBuildFile(io)) {
            try report(context, .warning, "skipped: there is no build.zig", .{});
            skipped_count += 1;
            continue;
        }
        // A check that stops must not hide the result of the other checks.
        const passed = runner.passes(check) catch |err| stopped: {
            if (err != error.Reported) try report(context, .failure, "{s} stopped: {t}", .{ @tagName(check), err });
            break :stopped false;
        };
        if (!passed) try failed.append(arena, @tagName(check));
    }
    if (failed.items.len == 0) {
        const run_count = checks.len - skipped_count;
        if (skipped_count == 0) {
            try report(context, .success, "check: {d} of {d} passed", .{ run_count, run_count });
        } else {
            const counts = .{ run_count, run_count, skipped_count };
            try report(context, .success, "check: {d} of {d} passed, {d} skipped", counts);
        }

        return 0;
    }
    try report(context, .failure, "check: failed: {s}", .{try std.mem.join(arena, ", ", failed.items)});

    return 1;
}

/// What the checks share: `tests` and `mutate` use one run of `zig build`.
const Runner = struct {
    context: commands.Context,
    step: []const u8,
    extra: []const [:0]const u8,
    built: ?zig_build.Result = null,

    fn passes(runner: *Runner, check: Check) !bool {
        switch (check) {
            .lint => return try commands.lint(runner.context, &.{}, .check) == 0,
            .mutate => return runner.passesMutate(),
            .tests => return commands.judgeTests(runner.context, try runner.build()),
            .docs => return try commands.docsCheck(runner.context, null, .check) == 0,
        }
    }

    /// `mutate` needs tests that pass. It takes the modules from their build.
    fn passesMutate(runner: *Runner) !bool {
        const built = if (commands.hasBuildFile(runner.context.init.io)) try runner.build() else null;
        if (built) |result| {
            if (!result.passed) {
                try report(runner.context, .warning, "mutate does not run, because the tests fail", .{});

                return false;
            }
        }

        return try commands.mutate(runner.context, &.{}, .check, built) == 0;
    }

    fn build(runner: *Runner) !zig_build.Result {
        if (runner.built) |built| return built;
        const built = try commands.runBuild(runner.context, runner.step, runner.extra);
        runner.built = built;

        return built;
    }
};

/// `checks` in the same order, with only the first of each check.
pub fn withoutRepeats(arena: Allocator, checks: []const Check) Allocator.Error![]const Check {
    var found: std.ArrayList(Check) = .empty;
    var seen: std.EnumSet(Check) = .empty;
    for (checks) |check| {
        if (seen.contains(check)) continue;
        seen.insert(check);
        try found.append(arena, check);
    }

    return found.items;
}

/// The checks of `names`, or all of them for no names.
pub fn chooseChecks(arena: Allocator, names: []const []const u8) Allocator.Error![]const Check {
    if (names.len == 0) return &all_checks;

    const checks = try arena.alloc(Check, names.len);
    for (checks, names) |*check, name| {
        check.* = std.meta.stringToEnum(Check, name) orelse
            std.process.fatal("unknown check {s}. The checks are {s}.", .{ name, names_listed });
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
