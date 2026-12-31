//! `toolsx bench`: it runs programs many times and measures each run. See
//! bench.md.

const std = @import("std");
const builtin = @import("builtin");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const stdx = @import("stdx");
const Progress = @import("progress.zig").Progress;
const report = @import("report.zig");
const style = @import("../style.zig");

/// The measured runs of each benchmark when nothing gives a number.
pub const runs_default = 10;
/// The largest number of runs, and of warmup runs.
pub const runs_max = 100_000;

/// One program to measure.
pub const Target = struct {
    /// The name in the report.
    name: []const u8,
    /// The program and its arguments.
    argv: []const []const u8,
    /// The directory it runs in. Null is the current directory.
    directory: ?[]const u8 = null,
};

/// Where the output of a measured program goes.
pub const Output = enum { ignore, inherit };

/// How to measure.
pub const Options = struct {
    runs: u32 = runs_default,
    warmup_runs: u32 = 0,
    alternate_runs: bool = true,
    timeout: ?Io.Duration = null,
    output: Output = .ignore,
};

/// One measured run.
pub const Sample = struct {
    /// The time from the start of the program to its end.
    wall_ns: u64,
    /// The largest resident memory. Null when the system gives no number.
    memory_peak_bytes: ?u64 = null,
};

/// Why a benchmark stopped.
pub const Failure = union(enum) {
    exit_code: u8,
    signal,
    timed_out,
    unknown,
    /// The program did not start. It holds the name of the error.
    not_started: []const u8,
};

/// What one run gave.
pub const Outcome = union(enum) {
    sample: Sample,
    failure: Failure,
};

/// One run in the order of the measurement.
pub const Step = struct {
    benchmark_index: u32,
    /// A warmup run gives no sample.
    warmup: bool,
    /// The number of this run among those of its kind, from 0.
    run_index: u32,
};

/// The samples of one benchmark.
pub const Result = struct {
    name: []const u8,
    samples: []const Sample,
    /// Null when each run passed.
    failure: ?Failure,
};

/// The order of all runs: the warmup runs, then the measured runs. With
/// `alternate_runs`, each round runs each benchmark once, in a random order.
pub fn order(
    /// Owns the result.
    arena: Allocator,
    benchmark_count: u32,
    options: Options,
    /// Gives the order within a round.
    random: std.Random,
) Allocator.Error![]const Step {
    var steps: std.ArrayList(Step) = .empty;
    const indexes = try arena.alloc(u32, benchmark_count);
    for (indexes, 0..) |*index, position| index.* = @intCast(position);

    for ([_]bool{ true, false }) |warmup| {
        const round_count = if (warmup) options.warmup_runs else options.runs;
        if (!options.alternate_runs) continue;
        for (0..round_count) |round| {
            random.shuffle(u32, indexes);
            for (indexes) |index| {
                try steps.append(arena, .{ .benchmark_index = index, .warmup = warmup, .run_index = @intCast(round) });
            }
        }
    }
    if (options.alternate_runs) return steps.items;

    for (0..benchmark_count) |index| {
        for (0..options.warmup_runs + options.runs) |run_number| {
            const warmup = run_number < options.warmup_runs;
            const run_index = if (warmup) run_number else run_number - options.warmup_runs;
            const step: Step = .{ .benchmark_index = @intCast(index), .warmup = warmup, .run_index = @intCast(run_index) };
            try steps.append(arena, step);
        }
    }

    return steps.items;
}

/// Runs each step. A benchmark that fails does not run again.
///
/// `host` has `started(Step)`, `execute(benchmark_index) !Outcome` and
/// `finished(Step, Outcome)`.
pub fn measure(
    /// Owns the result.
    arena: Allocator,
    names: []const []const u8,
    steps: []const Step,
    host: anytype,
) ![]const Result {
    const samples = try arena.alloc(std.ArrayList(Sample), names.len);
    @memset(samples, .empty);
    const failures = try arena.alloc(?Failure, names.len);
    @memset(failures, null);

    for (steps) |step| {
        const index = step.benchmark_index;
        if (failures[index] != null) continue;
        try host.started(step);
        const outcome: Outcome = try host.execute(index);
        switch (outcome) {
            .sample => |sample| if (!step.warmup) try samples[index].append(arena, sample),
            .failure => |failure| failures[index] = failure,
        }
        try host.finished(step, outcome);
    }

    const results = try arena.alloc(Result, names.len);
    for (results, names, samples, failures) |*result, name, list, failure| {
        result.* = .{ .name = name, .samples = list.items, .failure = failure };
    }

    return results;
}

/// Runs the programs and tells the progress.
const Host = struct {
    init: std.process.Init,
    targets: []const Target,
    options: Options,
    progress: *Progress,

    pub fn started(host: *Host, step: Step) !void {
        const count = if (step.warmup) host.options.warmup_runs else host.options.runs;
        try host.progress.started(.{
            .benchmark_index = step.benchmark_index,
            .name = host.targets[step.benchmark_index].name,
            .warmup = step.warmup,
            .run_number = step.run_index + 1,
            .run_count = count,
        });
    }

    pub fn execute(host: *Host, benchmark_index: u32) !Outcome {
        const target = host.targets[benchmark_index];
        const gpa = host.init.gpa;
        const stream: stdx.os.Output = switch (host.options.output) {
            .ignore => .ignore,
            .inherit => .inherit,
        };
        var result = stdx.os.run(gpa, host.init.io, target.argv, .{
            .cwd = target.directory,
            .stdout = stream,
            .stderr = stream,
            .timeout = host.options.timeout,
        }) catch |err| {
            if (err == error.Canceled) return err;

            return .{ .failure = .{ .not_started = @errorName(err) } };
        };
        defer result.deinit(gpa);

        return outcomeOf(result);
    }

    pub fn finished(host: *Host, step: Step, outcome: Outcome) !void {
        const name = host.targets[step.benchmark_index].name;
        switch (outcome) {
            .sample => |sample| try host.progress.finished(step.benchmark_index, sample.wall_ns),
            .failure => |failure| try host.progress.failed(name, failure),
        }
    }
};

fn outcomeOf(result: stdx.os.RunResult) Outcome {
    switch (result.status) {
        .exited => |code| if (code != 0) return .{ .failure = .{ .exit_code = code } },
        .signalled => return .{ .failure = .signal },
        .timed_out => return .{ .failure = .timed_out },
        .memory_exceeded, .unknown => return .{ .failure = .unknown },
    }

    return .{ .sample = .{
        .wall_ns = @intCast(@max(result.duration.nanoseconds, 0)),
        .memory_peak_bytes = if (result.memory_peak) |peak| peak.bytes else null,
    } };
}

/// Measures the targets and writes the report. Returns 1 when one failed.
pub fn run(
    /// The process.
    init: std.process.Init,
    /// The programs. It is not empty.
    targets: []const Target,
    options: Options,
    /// The colour modes of the output.
    color: style.Modes,
) !u8 {
    if (comptime !(builtin.os.tag == .linux or builtin.os.tag.isDarwin())) {
        std.log.err("bench runs on macOS and Linux only", .{});

        return error.Reported;
    } else {
        return runSupported(init, targets, options, color);
    }
}

fn runSupported(init: std.process.Init, targets: []const Target, options: Options, color: style.Modes) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const names = try arena.alloc([]const u8, targets.len);
    for (names, targets) |*name, target| name.* = target.name;

    var seed: u64 = undefined;
    io.random(std.mem.asBytes(&seed));
    var generator: std.Random.DefaultPrng = .init(seed);
    const steps = try order(arena, @intCast(targets.len), options, generator.random());

    const start: Io.Timestamp = .now(io, .awake);
    const results = measured: {
        var progress: Progress = try .init(arena, io, color.err, targets.len, steps.len, options.output == .inherit);
        progress.startDrawing();
        defer progress.stop();
        var host: Host = .{ .init = init, .targets = targets, .options = options, .progress = &progress };
        break :measured try measure(arena, names, steps, &host);
    };
    const total = start.durationTo(.now(io, .awake));

    var buffer: [4096]u8 = undefined;
    var stdout = Io.File.stdout().writerStreaming(io, &buffer);
    const terminal: Io.Terminal = .{ .writer = &stdout.interface, .mode = color.out };
    const histogram = try Io.File.stdout().isTty(io);
    try report.write(arena, terminal, results, .{ .histogram = histogram, .total_ns = @intCast(total.nanoseconds) });
    try stdout.interface.flush();

    for (results) |result| {
        if (result.failure != null) return 1;
    }

    return 0;
}

test {
    _ = @import("tests/bench_test.zig");
    _ = @import("tests/report_test.zig");
}
