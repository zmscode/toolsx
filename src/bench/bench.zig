//! `toolsx bench`: it measures programs and functions, and compares them. See
//! bench.md.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const stdx = @import("stdx");
const measure = @import("measure.zig");
const Progress = @import("progress.zig").Progress;

/// Where the output of a measured program goes.
pub const Output = enum { ignore, pipe, inherit };

/// One program to measure.
pub const Target = struct {
    /// The name in the report.
    name: []const u8,
    /// The program and its arguments.
    argv: []const []const u8,
    /// The directory it runs in. Null is the current directory.
    directory: ?[]const u8 = null,
    /// The index of the target that this one is compared with, such as the same
    /// command of an earlier commit.
    baseline: ?usize = null,
};

/// The result of one benchmark, of a program or of a function.
pub const Measured = struct {
    name: []const u8,
    /// The time of each run of a program, or of each sample of a function.
    times_ns: []const f64,
    /// The mean processor time of a run in user code.
    cpu_user_ns: ?f64 = null,
    /// The mean processor time of the system for a run.
    cpu_system_ns: ?f64 = null,
    /// The largest resident memory of all runs.
    memory_peak_bytes: ?u64 = null,
    /// The allocations of one iteration of a function.
    allocations: ?f64 = null,
    /// The bytes that one iteration of a function asks for.
    bytes: ?f64 = null,
    /// The bytes that a function handles each second.
    bytes_per_second: ?f64 = null,
    /// The iterations of each sample of a function.
    iterations: ?u64 = null,
    failure: ?measure.Failure = null,
    stop: measure.Stop = .exact,
    /// The index of the result that this one is compared with.
    baseline: ?usize = null,
    /// The name of a function without its size, to fit the growth.
    group: []const u8 = "",
    /// The input size of a function. Null for none.
    size: ?usize = null,
};

/// How to measure programs.
pub const Options = struct {
    plan: measure.Plan = .{},
    timeout: ?Io.Duration = null,
    output: Output = .ignore,
    /// Gives the order of the runs.
    seed: u64 = 0,
};

/// Runs the programs and tells the progress.
const Host = struct {
    init: std.process.Init,
    targets: []const Target,
    options: Options,
    progress: *Progress,

    pub fn execute(host: *Host, step: measure.Step) !measure.Outcome {
        const index = step.benchmark_index;
        const plan = host.options.plan;
        try host.progress.started(.{
            .phase = if (step.warmup) .warmup else .measure,
            .name = host.targets[index].name,
            .benchmark_index = index,
            .run_number = step.run_number,
            .run_count = if (step.warmup) plan.warmup_runs else plan.runs,
        });
        const outcome = try host.start(host.targets[index]);
        switch (outcome) {
            .sample => |sample| try host.progress.finished(index, sample.wall_ns),
            .failure => |failure| try host.progress.failed(host.targets[index].name, failure),
        }

        return outcome;
    }

    fn start(host: *Host, target: Target) !measure.Outcome {
        const gpa = host.init.gpa;
        const stream: stdx.os.Output = switch (host.options.output) {
            .ignore => .ignore,
            .pipe => .discard,
            .inherit => .inherit,
        };
        var result = stdx.os.run(gpa, host.init.io, target.argv, .{
            .cwd = target.directory,
            .stdout = stream,
            .stderr = stream,
            .timeout = host.options.timeout,
            .stop_children = true,
        }) catch |err| {
            if (err == error.Canceled) return err;

            return .{ .failure = .{ .not_started = @errorName(err) } };
        };
        defer result.deinit(gpa);

        return outcomeOf(result);
    }
};

fn outcomeOf(result: stdx.os.RunResult) measure.Outcome {
    switch (result.status) {
        .exited => |code| if (code != 0) return .{ .failure = .{ .exit_code = code } },
        .signalled => return .{ .failure = .signal },
        .timed_out => return .{ .failure = .timed_out },
        .memory_exceeded, .unknown => return .{ .failure = .unknown },
    }

    return .{ .sample = .{
        .wall_ns = nanoseconds(result.duration),
        .cpu_user_ns = if (result.cpu_user) |time| nanoseconds(time) else null,
        .cpu_system_ns = if (result.cpu_system) |time| nanoseconds(time) else null,
        .memory_peak_bytes = if (result.memory_peak) |peak| peak.bytes else null,
    } };
}

fn nanoseconds(duration: Io.Duration) u64 {
    return @intCast(@max(duration.nanoseconds, 0));
}

/// Measures each program.
pub fn programs(
    /// The process. Its arena owns the result.
    init: std.process.Init,
    /// It is not empty.
    targets: []const Target,
    options: Options,
    /// The colour mode of standard error.
    mode: Io.Terminal.Mode,
) ![]const Measured {
    const arena = init.arena.allocator();
    var generator: std.Random.DefaultPrng = .init(options.seed);
    const count: u32 = @intCast(targets.len);
    const plan = options.plan;
    const step_count: ?usize = if (plan.runs) |runs| count * (runs + plan.warmup_runs) else null;

    var progress: Progress = try .init(arena, init.io, mode, count, step_count, options.output == .inherit);
    progress.startDrawing();
    defer progress.stop();
    var host: Host = .{ .init = init, .targets = targets, .options = options, .progress = &progress };
    const results = try measure.run(arena, count, plan, generator.random(), &host);

    const measured = try arena.alloc(Measured, targets.len);
    for (measured, targets, results) |*one, target, result| one.* = try summaryOf(arena, target, result);

    return measured;
}

/// The result of a target from the samples of its runs.
pub fn summaryOf(arena: Allocator, target: Target, result: measure.Result) Allocator.Error!Measured {
    const times = try arena.alloc(f64, result.samples.len);
    var user: stdx.math.Summary = .{};
    var system: stdx.math.Summary = .{};
    var peak: ?u64 = null;
    for (times, result.samples) |*time, sample| {
        time.* = @floatFromInt(sample.wall_ns);
        if (sample.cpu_user_ns) |ns| user.add(@floatFromInt(ns));
        if (sample.cpu_system_ns) |ns| system.add(@floatFromInt(ns));
        if (sample.memory_peak_bytes) |bytes| peak = @max(peak orelse 0, bytes);
    }

    return .{
        .name = target.name,
        .times_ns = times,
        .cpu_user_ns = if (user.count > 0) user.mean else null,
        .cpu_system_ns = if (system.count > 0) system.mean else null,
        .memory_peak_bytes = peak,
        .failure = result.failure,
        .stop = result.stop,
        .baseline = target.baseline,
    };
}

test {
    _ = @import("tests/bench_test.zig");
    _ = @import("tests/report_test.zig");
    _ = @import("tests/log_test.zig");
    _ = @import("tests/functions_test.zig");
    _ = @import("tests/revisions_test.zig");
    _ = @import("session.zig");
}
