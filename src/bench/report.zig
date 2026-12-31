//! The text of the results of `toolsx bench`. It reads no clock and starts no
//! program.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const stdx = @import("stdx");
const bench = @import("bench.zig");
const style = @import("../style.zig");

const SampleSummary = stdx.math.SampleSummary;

/// The deviation, as a share of the mean, above which the spread is wide.
const wide_spread_share = 0.1;
/// The number of bars of the histogram.
const bin_count = 20;
/// With fewer samples, a histogram shows no shape.
const histogram_samples_min = 5;

/// A reason to doubt a result. A warning never removes a sample.
pub const Warning = enum {
    outliers,
    slow_first_run,
    wide_spread,
};

/// What the report shows besides the numbers.
pub const Options = struct {
    /// Draws the spread of the samples.
    histogram: bool = false,
    /// The time of the whole measurement.
    total_ns: u64 = 0,
};

/// The summary of the times of `samples`, in nanoseconds. Null for none.
pub fn summarise(arena: Allocator, samples: []const bench.Sample) Allocator.Error!?SampleSummary {
    const times = try arena.alloc(f64, samples.len);
    for (times, samples) |*time, sample| time.* = @floatFromInt(sample.wall_ns);

    return SampleSummary.of(times);
}

/// The warnings of one benchmark.
pub fn warnings(samples: []const bench.Sample, summary: SampleSummary) std.EnumSet(Warning) {
    var found: std.EnumSet(Warning) = .empty;
    if (summary.outliers_low + summary.outliers_high > 0) found.insert(.outliers);
    const reach = 1.5 * (summary.quartile_high - summary.quartile_low);
    if (@as(f64, @floatFromInt(samples[0].wall_ns)) > summary.quartile_high + reach) {
        found.insert(.slow_first_run);
    }
    if (summary.deviation > wide_spread_share * summary.mean) found.insert(.wide_spread);

    return found;
}

/// Writes a time with the unit that fits it, such as `12.4 ms`.
pub fn writeDuration(writer: *Io.Writer, ns: u64) Io.Writer.Error!void {
    const value: f64 = @floatFromInt(ns);
    if (ns < std.time.ns_per_us) return writer.print("{d} ns", .{ns});
    if (ns < std.time.ns_per_ms) return writer.print("{d:.1} µs", .{value / std.time.ns_per_us});
    if (ns < std.time.ns_per_s) return writer.print("{d:.1} ms", .{value / std.time.ns_per_ms});
    try writer.print("{d:.2} s", .{value / std.time.ns_per_s});
}

/// Writes why a benchmark stopped, after its name.
pub fn writeFailure(writer: *Io.Writer, failure: bench.Failure) Io.Writer.Error!void {
    switch (failure) {
        .exit_code => |code| try writer.print("exited with code {d}. See it with --output=inherit.", .{code}),
        .signal => try writer.writeAll("was stopped by a signal"),
        .timed_out => try writer.writeAll("took longer than the timeout"),
        .unknown => try writer.writeAll("ended in an unknown way"),
        .not_started => |name| try writer.print("did not start: {s}", .{name}),
    }
}

/// Writes each result, then how they compare.
pub fn write(
    /// Memory for the work.
    arena: Allocator,
    terminal: Io.Terminal,
    results: []const bench.Result,
    options: Options,
) !void {
    const writer = terminal.writer;
    const means = try arena.alloc(?f64, results.len);
    for (results, means) |result, *mean| {
        // The times of a benchmark that failed say nothing.
        const summary = if (result.failure == null) try summarise(arena, result.samples) else null;
        mean.* = if (summary) |found| found.mean else null;
        try style.print(terminal, .heading, "{s}", .{result.name});
        try writer.writeByte('\n');
        if (summary) |found| {
            try writeResult(terminal, result, found, options);
        } else {
            try style.print(terminal, .failure, "  failed", .{});
            try writer.writeByte('\n');
        }
        try writer.writeByte('\n');
    }
    try writeComparison(terminal, results, means);
    try writer.writeAll("total time: ");
    try writeDuration(writer, options.total_ns);
    try writer.writeByte('\n');
}

fn writeResult(terminal: Io.Terminal, result: bench.Result, summary: SampleSummary, options: Options) !void {
    const writer = terminal.writer;
    try writer.writeAll("  mean    ");
    try writeNanoseconds(writer, summary.mean);
    try writer.writeAll(" ± ");
    try writeNanoseconds(writer, summary.deviation);
    try writer.print("   {d} runs\n  median  ", .{summary.count});
    try writeNanoseconds(writer, summary.median);
    try writer.writeAll("   range ");
    try writeNanoseconds(writer, summary.min);
    try writer.writeAll(" to ");
    try writeNanoseconds(writer, summary.max);
    try writer.writeByte('\n');
    try writeMemory(writer, result.samples);
    if (options.histogram) try writeHistogram(terminal, result.samples, summary);
    try writeWarnings(terminal, result.samples, summary);
}

fn writeNanoseconds(writer: *Io.Writer, ns: f64) Io.Writer.Error!void {
    try writeDuration(writer, @intFromFloat(@round(ns)));
}

fn writeMemory(writer: *Io.Writer, samples: []const bench.Sample) Io.Writer.Error!void {
    var peak: u64 = 0;
    for (samples) |sample| peak = @max(peak, sample.memory_peak_bytes orelse 0);
    if (peak == 0) return;
    const mebibytes = @as(f64, @floatFromInt(peak)) / (1024 * 1024);
    try writer.print("  memory  {d:.1} MiB at most\n", .{mebibytes});
}

fn writeHistogram(terminal: Io.Terminal, samples: []const bench.Sample, summary: SampleSummary) !void {
    const width = summary.max - summary.min;
    if (width <= 0 or samples.len < histogram_samples_min) return;
    var bins: [bin_count]u64 = @splat(0);
    for (samples) |sample| {
        const share = (@as(f64, @floatFromInt(sample.wall_ns)) - summary.min) / width;
        const index: usize = @intFromFloat(share * bin_count);
        bins[@min(index, bin_count - 1)] += 1;
    }
    try terminal.writer.writeAll("  spread  ");
    try stdx.Io.Terminal.draw.writeSparkline(terminal, &bins, .{});
    try terminal.writer.writeByte('\n');
}

fn writeWarnings(terminal: Io.Terminal, samples: []const bench.Sample, summary: SampleSummary) !void {
    var found = warnings(samples, summary).iterator();
    while (found.next()) |warning| {
        try style.print(terminal, .warning, "  warning:", .{});
        const writer = terminal.writer;
        switch (warning) {
            .outliers => try writer.print(" {d} of {d} runs are outliers\n", .{
                summary.outliers_low + summary.outliers_high,
                summary.count,
            }),
            .slow_first_run => try writer.writeAll(" the first run is much slower. Try --warmup=1\n"),
            .wide_spread => try writer.print(" the deviation is {d:.0} % of the mean\n", .{
                100 * summary.deviation / summary.mean,
            }),
        }
    }
}

/// Writes each benchmark relative to the fastest. It writes nothing for fewer
/// than two that passed.
fn writeComparison(terminal: Io.Terminal, results: []const bench.Result, means: []const ?f64) !void {
    var fastest: ?usize = null;
    var passed_count: usize = 0;
    for (means, 0..) |found, index| {
        const mean = found orelse continue;
        passed_count += 1;
        if (fastest == null or mean < means[fastest.?].?) fastest = index;
    }
    if (passed_count < 2) return;

    const best = fastest.?;
    try style.print(terminal, .success, "{s}", .{results[best].name});
    try terminal.writer.writeAll(" is the fastest\n");
    for (results, means, 0..) |result, found, index| {
        const mean = found orelse continue;
        if (index == best) continue;
        // A time of 0 cannot be a divisor.
        const ratio = mean / @max(means[best].?, 1);
        try terminal.writer.print("  {d:.2} times faster than {s}\n", .{ ratio, result.name });
    }
    try terminal.writer.writeByte('\n');
}
