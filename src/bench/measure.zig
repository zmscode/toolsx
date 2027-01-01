//! The order of the runs of programs, and when a benchmark has enough of them.
//! It starts no program: a host does that.

const std = @import("std");
const Allocator = std.mem.Allocator;
const stdx = @import("stdx");

/// Without an exact number, each benchmark runs at least this many times.
pub const runs_min = 10;
/// The largest number of runs of a benchmark without an exact number.
const auto_runs_max = 100;
/// The measured time of a benchmark without an exact number, after `runs_min`.
const auto_time_max_ns = 60 * std.time.ns_per_s;
/// A result is stable when half of its 95 % interval is within this part of the
/// mean.
const stable_part = 0.02;
/// The largest number of runs, and of warmup runs, that a user can give.
pub const runs_max = 100_000;

/// One measured run.
pub const Sample = struct {
    /// The time from the start of the program to its end.
    wall_ns: u64,
    /// Processor time in user code. Null when the system gives no number.
    cpu_user_ns: ?u64 = null,
    /// Processor time of the system. Null when the system gives no number.
    cpu_system_ns: ?u64 = null,
    /// The largest resident memory. Null when the system gives no number.
    memory_peak_bytes: ?u64 = null,
};

/// Why a benchmark failed.
pub const Failure = union(enum) {
    exit_code: u8,
    signal,
    timed_out,
    unknown,
    /// The program did not start. It holds the name of the error.
    not_started: []const u8,
    /// The harness of a function benchmark did not give a result.
    no_result,
};

/// What one run gave.
pub const Outcome = union(enum) {
    sample: Sample,
    failure: Failure,
};

/// Why a benchmark has no more runs.
pub const Stop = enum {
    /// It reached the exact number of runs.
    exact,
    /// The mean is stable.
    stable,
    /// It reached the largest number of runs before the mean was stable.
    run_limit,
    /// It reached the time limit before the mean was stable.
    time_limit,
};

/// How many runs, and in which order.
pub const Plan = struct {
    /// The exact number of measured runs. Null runs until the mean is stable.
    runs: ?u32 = null,
    warmup_runs: u32 = 0,
    alternate_runs: bool = true,
};

/// One run.
pub const Step = struct {
    benchmark_index: u32,
    /// A warmup run gives no sample.
    warmup: bool,
    /// The number of this run among those of its kind, from 1.
    run_number: u32,
};

/// The samples of one benchmark.
pub const Result = struct {
    samples: []const Sample,
    /// Null when each run passed.
    failure: ?Failure,
    stop: Stop,
};

/// The state of one benchmark while it runs.
const Series = struct {
    samples: std.ArrayList(Sample) = .empty,
    times: stdx.math.Summary = .{},
    total_ns: u64 = 0,
    failure: ?Failure = null,
    stop: ?Stop = null,
};

/// Tells why a series with these times has enough runs. Null means that it needs
/// one more.
pub fn stopReason(plan: Plan, times: stdx.math.Summary, total_ns: u64) ?Stop {
    if (plan.runs) |runs| return if (times.count >= runs) .exact else null;
    if (times.count < runs_min) return null;
    if (stdx.math.MeanInterval.of(times)) |interval| {
        if ((interval.relative() orelse 0) <= stable_part) return .stable;
    }
    if (times.count >= auto_runs_max) return .run_limit;

    return if (total_ns >= auto_time_max_ns) .time_limit else null;
}

/// Runs the benchmarks until each one has enough runs. A benchmark that fails does
/// not run again.
///
/// With `alternate_runs`, each round runs each benchmark once, in a random order.
/// `host` has `execute(Step) !Outcome`.
pub fn run(
    /// Owns the result.
    arena: Allocator,
    benchmark_count: u32,
    plan: Plan,
    /// Gives the order within a round.
    random: std.Random,
    host: anytype,
) ![]const Result {
    const series = try arena.alloc(Series, benchmark_count);
    @memset(series, .{});
    const indexes = try arena.alloc(u32, benchmark_count);
    for (indexes, 0..) |*index, position| index.* = @intCast(position);

    const group_size: usize = if (plan.alternate_runs) benchmark_count else 1;
    var start: usize = 0;
    while (start < benchmark_count) : (start += group_size) {
        try runGroup(arena, indexes[start..][0..group_size], series, plan, random, host);
    }

    const results = try arena.alloc(Result, benchmark_count);
    for (results, series) |*result, one| {
        result.* = .{ .samples = one.samples.items, .failure = one.failure, .stop = one.stop orelse .exact };
    }

    return results;
}

/// Runs the rounds of one group: first the warmup, then the measured runs.
fn runGroup(
    arena: Allocator,
    group: []u32,
    series: []Series,
    plan: Plan,
    random: std.Random,
    host: anytype,
) !void {
    for (0..plan.warmup_runs) |round| {
        random.shuffle(u32, group);
        for (group) |index| {
            if (series[index].failure != null) continue;
            const step: Step = .{ .benchmark_index = index, .warmup = true, .run_number = @intCast(round + 1) };
            const outcome: Outcome = try host.execute(step);
            if (outcome == .failure) series[index].failure = outcome.failure;
        }
    }

    // Each round adds a run to each benchmark that needs one, so no series needs
    // more rounds than the largest number of runs.
    for (0..runs_max + 1) |_| {
        random.shuffle(u32, group);
        var ran = false;
        for (group) |index| {
            const one = &series[index];
            if (one.failure != null or one.stop != null) continue;
            ran = true;
            const number: u32 = @intCast(one.samples.items.len + 1);
            const step: Step = .{ .benchmark_index = index, .warmup = false, .run_number = number };
            const outcome: Outcome = try host.execute(step);
            switch (outcome) {
                .failure => |failure| one.failure = failure,
                .sample => |sample| {
                    try one.samples.append(arena, sample);
                    one.times.add(@floatFromInt(sample.wall_ns));
                    one.total_ns += sample.wall_ns;
                    one.stop = stopReason(plan, one.times, one.total_ns);
                },
            }
        }
        if (!ran) return;
    }
}
