const std = @import("std");
const testing = std.testing;
const bench = @import("../bench.zig");
const log = @import("../log.zig");

test "a line of the log gives its machine back" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var line: std.Io.Writer.Allocating = .init(arena.allocator());
    const run: log.Run = .{ .machine = .current("0.17.1"), .time = .fromNanoseconds(0) };
    const results = [_]bench.Measured{.{ .name = "a", .times_ns = &.{ 1, 2, 3 } }};

    try log.write(arena.allocator(), &line.writer, run, &results, true);
    const found = log.lastMachine(arena.allocator(), line.written()).?;

    try testing.expect(found.matches(run.machine));
    try testing.expect(!found.matches(.current("0.18.0")));
    try testing.expect(std.mem.find(u8, line.written(), "\"time\":\"1970-01-01T00:00:00Z\"") != null);
}

test "an empty or wrong history has no machine" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    try testing.expectEqual(null, log.lastMachine(arena.allocator(), ""));
    try testing.expectEqual(null, log.lastMachine(arena.allocator(), "not json\n"));
}
