const std = @import("std");
const testing = std.testing;
const bench = @import("../bench.zig");

/// A host that starts no program. The benchmark `failing` fails its first run.
const FakeHost = struct {
    failing: ?u32 = null,
    run_count: u64 = 0,

    pub fn started(_: *FakeHost, _: bench.Step) !void {}

    pub fn execute(host: *FakeHost, benchmark_index: u32) !bench.Outcome {
        host.run_count += 1;
        if (host.failing == benchmark_index) return .{ .failure = .{ .exit_code = 3 } };

        return .{ .sample = .{ .wall_ns = host.run_count } };
    }

    pub fn finished(_: *FakeHost, _: bench.Step, _: bench.Outcome) !void {}
};

fn steps(arena: std.mem.Allocator, options: bench.Options) ![]const bench.Step {
    var generator: std.Random.DefaultPrng = .init(1);

    return bench.order(arena, 2, options, generator.random());
}

test "order runs each benchmark once in each round, after the warmup" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const found = try steps(arena.allocator(), .{ .runs = 3, .warmup_runs = 1 });

    try testing.expectEqual(8, found.len);
    try testing.expect(found[0].warmup and found[1].warmup and !found[2].warmup);
    var round: usize = 0;
    while (round < found.len) : (round += 2) {
        try testing.expect(found[round].benchmark_index != found[round + 1].benchmark_index);
    }
}

test "order without alternate_runs finishes one benchmark first" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const found = try steps(arena.allocator(), .{ .runs = 2, .warmup_runs = 1, .alternate_runs = false });

    try testing.expectEqual(6, found.len);
    for (found, 0..) |step, index| try testing.expectEqual(index / 3, step.benchmark_index);
    try testing.expect(found[0].warmup and !found[1].warmup);
    try testing.expectEqual(1, found[2].run_index);
}

test "measure keeps no warmup sample and stops a benchmark that fails" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const order = try steps(arena.allocator(), .{ .runs = 3, .warmup_runs = 1 });
    var host: FakeHost = .{ .failing = 1 };

    const results = try bench.measure(arena.allocator(), &.{ "a", "b" }, order, &host);

    try testing.expectEqual(3, results[0].samples.len);
    try testing.expectEqual(null, results[0].failure);
    try testing.expectEqual(0, results[1].samples.len);
    try testing.expectEqual(3, results[1].failure.?.exit_code);
    try testing.expectEqual(5, host.run_count);
}
