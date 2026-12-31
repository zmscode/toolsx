const std = @import("std");
const testing = std.testing;
const bench = @import("../bench.zig");
const report = @import("../report.zig");

fn expectDuration(expected: []const u8, ns: u64) !void {
    var buffer: [32]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try report.writeDuration(&writer, ns);

    try testing.expectEqualStrings(expected, writer.buffered());
}

test "writeDuration chooses the unit" {
    try expectDuration("999 ns", 999);
    try expectDuration("1.5 µs", 1_500);
    try expectDuration("12.4 ms", 12_400_000);
    try expectDuration("2.50 s", 2_500_000_000);
}

test "warnings finds a slow first run" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var samples: [10]bench.Sample = @splat(.{ .wall_ns = 100 });
    samples[0].wall_ns = 900;

    const summary = (try report.summarise(arena.allocator(), &samples)).?;
    const found = report.warnings(&samples, summary);

    try testing.expect(found.contains(.outliers));
    try testing.expect(found.contains(.slow_first_run));
    try testing.expect(found.contains(.wide_spread));
}

test "warnings finds nothing in equal samples" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const samples: [10]bench.Sample = @splat(.{ .wall_ns = 100 });

    const summary = (try report.summarise(arena.allocator(), &samples)).?;

    try testing.expectEqual(0, report.warnings(&samples, summary).count());
}

test "write compares with the fastest, and leaves out a failure" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var buffer: [2048]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    const results = [_]bench.Result{
        .{ .name = "slow", .samples = &.{.{ .wall_ns = 300 }}, .failure = null },
        .{ .name = "fast", .samples = &.{.{ .wall_ns = 100 }}, .failure = null },
        .{ .name = "broken", .samples = &.{}, .failure = .signal },
    };

    try report.write(arena.allocator(), .{ .writer = &writer, .mode = .no_color }, &results, .{});

    const text = writer.buffered();
    try testing.expect(std.mem.find(u8, text, "fast is the fastest\n  3.00 times faster than slow\n") != null);
    try testing.expect(std.mem.find(u8, text, "broken\n  failed") != null);
    try testing.expect(std.mem.find(u8, text, "than broken") == null);
}
