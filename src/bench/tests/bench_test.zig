const std = @import("std");
const testing = std.testing;
const measure = @import("../measure.zig");

/// A host that starts no program. The benchmark `failing` fails its first run.
const FakeHost = struct {
    failing: ?u32 = null,
    /// Each time is different by this much.
    jitter_ns: u64 = 0,
    steps: [512]measure.Step = undefined,
    run_count: u32 = 0,

    pub fn execute(host: *FakeHost, step: measure.Step) !measure.Outcome {
        host.steps[host.run_count] = step;
        host.run_count += 1;
        if (host.failing == step.benchmark_index) return .{ .failure = .{ .exit_code = 3 } };

        return .{ .sample = .{ .wall_ns = 1_000 + host.jitter_ns * (host.run_count % 2) } };
    }
};

fn run(arena: std.mem.Allocator, plan: measure.Plan, host: *FakeHost) ![]const measure.Result {
    var generator: std.Random.DefaultPrng = .init(1);

    return measure.run(arena, 2, plan, generator.random(), host);
}

test "each round runs each benchmark once, after the warmup" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var host: FakeHost = .{};

    const results = try run(arena.allocator(), .{ .runs = 3, .warmup_runs = 1 }, &host);

    try testing.expectEqual(8, host.run_count);
    try testing.expectEqual(3, results[0].samples.len);
    try testing.expectEqual(.exact, results[0].stop);
    var index: usize = 0;
    while (index < host.run_count) : (index += 2) {
        try testing.expect(host.steps[index].benchmark_index != host.steps[index + 1].benchmark_index);
    }
}

test "without alternate_runs one benchmark finishes first" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var host: FakeHost = .{};

    _ = try run(arena.allocator(), .{ .runs = 2, .warmup_runs = 1, .alternate_runs = false }, &host);

    for (host.steps[0..host.run_count], 0..) |step, index| try testing.expectEqual(index / 3, step.benchmark_index);
}

test "a benchmark that fails does not run again" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var host: FakeHost = .{ .failing = 1 };

    const results = try run(arena.allocator(), .{ .runs = 3 }, &host);

    try testing.expectEqual(3, results[0].samples.len);
    try testing.expectEqual(3, results[1].failure.?.exit_code);
    try testing.expectEqual(4, host.run_count);
}

test "without a number of runs, equal times stop at the least number" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var host: FakeHost = .{};

    const results = try run(arena.allocator(), .{}, &host);

    try testing.expectEqual(measure.runs_min, results[0].samples.len);
    try testing.expectEqual(.stable, results[0].stop);
}

test "times that stay different stop at the run limit" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var host: FakeHost = .{ .jitter_ns = 5_000 };
    var generator: std.Random.DefaultPrng = .init(1);

    const results = try measure.run(arena.allocator(), 1, .{}, generator.random(), &host);

    try testing.expectEqual(.run_limit, results[0].stop);
    try testing.expectEqual(100, results[0].samples.len);
}
