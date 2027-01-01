const std = @import("std");
const testing = std.testing;
const bench = @import("../bench.zig");
const report = @import("../report.zig");

fn expectDuration(expected: []const u8, ns: f64) !void {
    var buffer: [32]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try report.writeTime(&writer, ns);

    try testing.expectEqualStrings(expected, writer.buffered());
}

test "writeDuration chooses the unit" {
    try expectDuration("0.75 ns", 0.75);
    try expectDuration("1.5 µs", 1_500);
    try expectDuration("12.4 ms", 12_400_000);
    try expectDuration("2.50 s", 2_500_000_000);
}

fn expectText(results: []const bench.Measured, options: report.Options, wanted: []const []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var buffer: [4096]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);

    try report.write(arena.allocator(), .{ .writer = &writer, .mode = .no_color }, results, options);

    for (wanted) |part| try testing.expect(std.mem.find(u8, writer.buffered(), part) != null);
}

test "warnings finds a slow first run" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var times: [10]f64 = @splat(100);
    times[0] = 900;
    const one: bench.Measured = .{ .name = "a", .times_ns = &times, .stop = .run_limit };

    const summary = (try report.summarise(arena.allocator(), &times)).?;
    const found = report.warnings(one, summary);

    try testing.expectEqual(4, found.count());
    try testing.expectEqual(900, times[0]);
}

test "write compares with the fastest, and leaves out a failure" {
    const results = [_]bench.Measured{
        .{ .name = "slow", .times_ns = &.{ 300, 300, 300 } },
        .{ .name = "fast", .times_ns = &.{ 100, 100, 100 } },
        .{ .name = "broken", .times_ns = &.{}, .failure = .signal },
    };

    try expectText(&results, .{ .compare_fastest = true }, &.{
        "fast is the fastest\n  slow: 3.00 times the time (3.00 to 3.00): slower\n",
        "broken\n  failed: was stopped by a signal",
    });
}

test "write compares with a baseline" {
    const results = [_]bench.Measured{
        .{ .name = "old", .times_ns = &.{ 100, 101, 99 } },
        .{ .name = "new", .times_ns = &.{ 100, 99, 101 }, .baseline = 0 },
    };

    try expectText(&results, .{}, &.{ "new against old\n  1.00 times the time", "within the noise" });
}

test "write tells how the time grows with the size" {
    const results = [_]bench.Measured{
        .{ .name = "f 10", .group = "f", .size = 10, .times_ns = &.{100}, .iterations = 1 },
        .{ .name = "f 100", .group = "f", .size = 100, .times_ns = &.{10_000}, .iterations = 1 },
        .{ .name = "f 1000", .group = "f", .size = 1000, .times_ns = &.{1_000_000}, .iterations = 1 },
    };

    try expectText(&results, .{}, &.{"f: time grows as size to the power 2.00"});
}
