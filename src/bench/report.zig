//! The text of the results of `toolsx bench`. It reads no clock and starts no
//! program.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const stdx = @import("stdx");
const bench = @import("bench.zig");
const measure = @import("measure.zig");
const style = @import("../style.zig");

const SampleSummary = stdx.math.SampleSummary;
const Comparison = stdx.math.Comparison;

/// The deviation, as a share of the mean, above which the spread is wide.
const wide_spread_share = 0.1;
/// The number of bars of the histogram.
const bin_count = 20;
/// With fewer samples, a histogram shows no shape.
const histogram_samples_min = 5;
/// A growth needs this many sizes.
const growth_sizes_min = 3;

/// A reason to doubt a result. A warning never removes a sample.
pub const Warning = enum {
    outliers,
    slow_first_run,
    wide_spread,
    not_stable,
};

/// What the report shows besides the numbers.
pub const Options = struct {
    /// Draws the spread of the samples.
    histogram: bool = false,
    /// Compares each result with the fastest one.
    compare_fastest: bool = false,
};

/// The summary of the times. Null for none.
pub fn summarise(arena: Allocator, times_ns: []const f64) Allocator.Error!?SampleSummary {
    // The summary sorts its list, and the order of the runs must stay.
    return SampleSummary.of(try arena.dupe(f64, times_ns));
}

/// The warnings of one benchmark.
pub fn warnings(one: bench.Measured, summary: SampleSummary) std.EnumSet(Warning) {
    var found: std.EnumSet(Warning) = .empty;
    if (summary.outliers_low + summary.outliers_high > 0) found.insert(.outliers);
    const reach = 1.5 * (summary.quartile_high - summary.quartile_low);
    // The samples of a function come after its warmup.
    const program = one.iterations == null;
    if (program and one.times_ns[0] > summary.quartile_high + reach) found.insert(.slow_first_run);
    if (summary.deviation > wide_spread_share * summary.mean) found.insert(.wide_spread);
    if (one.stop == .run_limit or one.stop == .time_limit) found.insert(.not_stable);

    return found;
}

/// Writes a whole number of nanoseconds with the unit that fits it.
pub fn writeDuration(writer: *Io.Writer, ns: u64) Io.Writer.Error!void {
    if (ns < std.time.ns_per_us) return writer.print("{d} ns", .{ns});
    try writeTime(writer, @floatFromInt(ns));
}

/// Writes a time with the unit that fits it, such as `12.4 ms`. Below 1 µs, it
/// keeps the fractions of a nanosecond.
pub fn writeTime(writer: *Io.Writer, ns: f64) Io.Writer.Error!void {
    if (ns < std.time.ns_per_us) return writer.print("{d:.2} ns", .{ns});
    if (ns < std.time.ns_per_ms) return writer.print("{d:.1} µs", .{ns / std.time.ns_per_us});
    if (ns < std.time.ns_per_s) return writer.print("{d:.1} ms", .{ns / std.time.ns_per_ms});
    try writer.print("{d:.2} s", .{ns / std.time.ns_per_s});
}

/// Writes a number of bytes with the unit that fits it.
fn writeBytes(writer: *Io.Writer, bytes: f64) Io.Writer.Error!void {
    if (bytes < 1024) return writer.print("{d:.0} B", .{bytes});
    if (bytes < 1024 * 1024) return writer.print("{d:.1} KiB", .{bytes / 1024});
    if (bytes < 1024 * 1024 * 1024) return writer.print("{d:.1} MiB", .{bytes / (1024 * 1024)});
    try writer.print("{d:.2} GiB", .{bytes / (1024 * 1024 * 1024)});
}

/// Writes why a benchmark failed, after its name.
pub fn writeFailure(writer: *Io.Writer, failure: measure.Failure) Io.Writer.Error!void {
    switch (failure) {
        .exit_code => |code| try writer.print("exited with code {d}. See it with --output=inherit.", .{code}),
        .signal => try writer.writeAll("was stopped by a signal"),
        .timed_out => try writer.writeAll("took longer than the timeout"),
        .unknown => try writer.writeAll("ended in an unknown way"),
        .not_started => |name| try writer.print("did not start: {s}", .{name}),
        .no_result => try writer.writeAll("gave no result. A panic or an error stopped it."),
    }
}

/// Writes each result, then how they compare.
pub fn write(
    /// Memory for the work.
    arena: Allocator,
    terminal: Io.Terminal,
    results: []const bench.Measured,
    options: Options,
) !void {
    const writer = terminal.writer;
    const summaries = try arena.alloc(?SampleSummary, results.len);
    for (results, summaries) |one, *summary| {
        // The times of a benchmark that failed say nothing.
        summary.* = if (one.failure == null) try summarise(arena, one.times_ns) else null;
        try style.print(terminal, .heading, "{s}", .{one.name});
        try writer.writeByte('\n');
        if (summary.*) |found| {
            try writeResult(terminal, one, found, options);
        } else {
            try style.print(terminal, .failure, "  failed:", .{});
            try writer.writeByte(' ');
            // A benchmark with no samples and no failure did not run.
            if (one.failure) |failure| try writeFailure(writer, failure) else try writer.writeAll("no run");
            try writer.writeByte('\n');
        }
        try writer.writeByte('\n');
    }
    try writeBaselines(terminal, results, summaries);
    if (options.compare_fastest) try writeFastest(terminal, results, summaries);
    try writeGrowth(terminal, results, summaries);
}

fn writeResult(terminal: Io.Terminal, one: bench.Measured, summary: SampleSummary, options: Options) !void {
    const writer = terminal.writer;
    try writer.writeAll("  mean    ");
    try writeTime(writer, summary.mean);
    try writer.writeAll(" ± ");
    try writeTime(writer, summary.deviation);
    if (one.iterations) |iterations| {
        try writer.print("   {d} samples of {d}\n  median  ", .{ summary.count, iterations });
    } else {
        try writer.print("   {d} runs\n  median  ", .{summary.count});
    }
    try writeTime(writer, summary.median);
    try writer.writeAll("   range ");
    try writeTime(writer, summary.min);
    try writer.writeAll(" to ");
    try writeTime(writer, summary.max);
    try writer.writeByte('\n');
    try writeCosts(writer, one);
    if (options.histogram) try writeHistogram(terminal, one.times_ns, summary);
    try writeWarnings(terminal, one, summary);
}

/// Writes the processor time, the memory and the allocations.
fn writeCosts(writer: *Io.Writer, one: bench.Measured) Io.Writer.Error!void {
    if (one.cpu_user_ns != null and one.cpu_system_ns != null) {
        try writer.writeAll("  cpu     user ");
        try writeTime(writer, one.cpu_user_ns.?);
        try writer.writeAll("   system ");
        try writeTime(writer, one.cpu_system_ns.?);
        try writer.writeByte('\n');
    }
    if (one.memory_peak_bytes) |peak| {
        try writer.writeAll("  memory  ");
        try writeBytes(writer, @floatFromInt(peak));
        try writer.writeAll(" at most\n");
    }
    if (one.allocations) |count| {
        try writer.print("  allocs  {d:.1} of ", .{count});
        try writeBytes(writer, one.bytes orelse 0);
        try writer.writeAll(" in one iteration\n");
    }
    if (one.bytes_per_second) |rate| {
        try writer.writeAll("  rate    ");
        try writeBytes(writer, rate);
        try writer.writeAll("/s\n");
    }
}

fn writeHistogram(terminal: Io.Terminal, times_ns: []const f64, summary: SampleSummary) !void {
    const width = summary.max - summary.min;
    if (width <= 0 or times_ns.len < histogram_samples_min) return;
    var bins: [bin_count]u64 = @splat(0);
    for (times_ns) |time| {
        const index: usize = @intFromFloat((time - summary.min) / width * bin_count);
        bins[@min(index, bin_count - 1)] += 1;
    }
    try terminal.writer.writeAll("  spread  ");
    try stdx.Io.Terminal.draw.writeSparkline(terminal, &bins, .{});
    try terminal.writer.writeByte('\n');
}

fn writeWarnings(terminal: Io.Terminal, one: bench.Measured, summary: SampleSummary) !void {
    var found = warnings(one, summary).iterator();
    while (found.next()) |warning| {
        try style.print(terminal, .warning, "  warning:", .{});
        const writer = terminal.writer;
        switch (warning) {
            .outliers => try writer.print(" {d} of {d} are outliers\n", .{
                summary.outliers_low + summary.outliers_high,
                summary.count,
            }),
            .slow_first_run => try writer.writeAll(" the first run is much slower. Try --warmup=1\n"),
            .wide_spread => try writer.print(" the deviation is {d:.0} % of the mean\n", .{
                100 * summary.deviation / summary.mean,
            }),
            .not_stable => try writer.print(" the mean was not stable when the {s} was reached\n", .{
                if (one.stop == .time_limit) "time limit" else "run limit",
            }),
        }
    }
}

fn timesOf(summary: SampleSummary) stdx.math.Summary {
    const count: f64 = @floatFromInt(summary.count);

    return .{
        .count = summary.count,
        .min = summary.min,
        .max = summary.max,
        .mean = summary.mean,
        .squares = summary.deviation * summary.deviation * @max(count - 1, 0),
    };
}

/// Writes the ratio of a comparison, its range and what it means.
fn writeRatio(terminal: Io.Terminal, comparison: Comparison) !void {
    const writer = terminal.writer;
    const ratio = comparison.ratio orelse return writer.writeAll("no ratio");
    try writer.print("{d:.2} times the time", .{ratio});
    if (comparison.ratio_range) |range| try writer.print(" ({d:.2} to {d:.2})", .{ range.low, range.high });
    try writer.writeAll(": ");
    switch (comparison.verdict) {
        .higher => try style.print(terminal, .failure, "slower", .{}),
        .lower => try style.print(terminal, .success, "faster", .{}),
        .within_noise => try style.print(terminal, .warning, "within the noise", .{}),
        .unknown => try style.print(terminal, .warning, "too few runs to tell", .{}),
    }
}

/// Writes each result that has a baseline against it.
fn writeBaselines(terminal: Io.Terminal, results: []const bench.Measured, summaries: []const ?SampleSummary) !void {
    var any = false;
    for (results, summaries) |one, found| {
        const at = one.baseline orelse continue;
        const summary = found orelse continue;
        const base = summaries[at] orelse continue;
        any = true;
        try terminal.writer.print("{s} against {s}\n  ", .{ one.name, results[at].name });
        try writeRatio(terminal, .of(timesOf(base), timesOf(summary)));
        try terminal.writer.writeByte('\n');
    }
    if (any) try terminal.writer.writeByte('\n');
}

/// Writes each result against the fastest. It writes nothing for fewer than two
/// that passed.
fn writeFastest(terminal: Io.Terminal, results: []const bench.Measured, summaries: []const ?SampleSummary) !void {
    var fastest: ?usize = null;
    var passed_count: usize = 0;
    for (summaries, 0..) |found, index| {
        const summary = found orelse continue;
        passed_count += 1;
        if (fastest == null or summary.mean < summaries[fastest.?].?.mean) fastest = index;
    }
    if (passed_count < 2) return;

    const best = fastest.?;
    try style.print(terminal, .success, "{s}", .{results[best].name});
    try terminal.writer.writeAll(" is the fastest\n");
    for (results, summaries, 0..) |one, found, index| {
        const summary = found orelse continue;
        if (index == best) continue;
        try terminal.writer.print("  {s}: ", .{one.name});
        try writeRatio(terminal, .of(timesOf(summaries[best].?), timesOf(summary)));
        try terminal.writer.writeByte('\n');
    }
    try terminal.writer.writeByte('\n');
}

/// The power of the size that the times of a group grow with. Null without enough
/// sizes.
pub fn growth(group: []const u8, results: []const bench.Measured, summaries: []const ?SampleSummary) ?f64 {
    var fit: stdx.math.LinearFit = .{};
    for (results, summaries) |one, found| {
        const summary = found orelse continue;
        const size = one.size orelse continue;
        // In a comparison, only the side of the current files has a size.
        if (size == 0 or !std.mem.eql(u8, one.group, group)) continue;
        if (summary.mean <= 0) continue;
        fit.add(@log(@as(f64, @floatFromInt(size))), @log(summary.mean));
    }
    if (fit.count < growth_sizes_min) return null;

    return fit.slope();
}

fn writeGrowth(terminal: Io.Terminal, results: []const bench.Measured, summaries: []const ?SampleSummary) !void {
    var previous: []const u8 = "";
    for (results) |one| {
        // The sizes of one group are next to each other.
        if (one.size == null or std.mem.eql(u8, one.group, previous)) continue;
        previous = one.group;
        const power = growth(one.group, results, summaries) orelse continue;
        try terminal.writer.print("{s}: time grows as size to the power {d:.2}\n", .{ one.group, power });
    }
}
