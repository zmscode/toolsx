const std = @import("std");
const mutate = @import("../mutate.zig");

const testing = std.testing;

/// Runs `sleep`, which stands for a compiler that hangs: it does no work and its
/// memory does not grow.
fn runHanging(limits: mutate.Limits) !mutate.Compiled {
    var directory = testing.tmpDir(.{});
    defer directory.cleanup();
    const log = try std.fs.path.join(testing.allocator, &.{ ".zig-cache", "tmp", &directory.sub_path, "log" });
    defer testing.allocator.free(log);

    return mutate.compile(testing.io, ".", &.{ "sleep", "30" }, log, limits);
}

test "a build that passes the time limit is stopped" {
    const result = try runHanging(.{ .memory_max = std.math.maxInt(u64), .time_max_ms = 100 });

    try testing.expectEqual(.time, result.stopped);
    try testing.expect(result.term == .signal);
}

test "a build that passes the memory limit is stopped" {
    const result = try runHanging(.{ .memory_max = 0, .time_max_ms = 20_000 });

    try testing.expectEqual(.memory, result.stopped);
}

test "the builds of the whole project have a time limit without a setting" {
    try testing.expectEqual(600, mutate.buildTimeMax(.{}).toSeconds());
    try testing.expectEqual(5, mutate.buildTimeMax(.{ .build_timeout = 5 }).toSeconds());
}
