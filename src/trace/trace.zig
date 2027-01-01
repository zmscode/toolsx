//! `toolsx trace`: a text summary of a trace file. See trace.md.

const std = @import("std");
const Io = std.Io;
const stdx = @import("stdx");
const data = @import("export.zig");
const report = @import("report.zig");
const stats = @import("stats.zig");
const style = @import("../style.zig");

/// The form of the output.
pub const Format = @import("config.zig").Format;
/// The column that sorts the rows.
pub const Order = stats.Order;
/// The rows that the report shows without `--top`.
pub const top_default = report.top_default;
/// The share below which a path is hidden without `--hide-below`, in percent.
pub const hide_below_default = report.hide_below_default;

/// What the command shows.
pub const Options = struct {
    order: Order = .self,
    /// The form of the output. `.json` and `.zon` hold everything, so they do
    /// not use `top` and `hide_below`.
    format: Format = .text,
    /// The most rows. 0 is all of them.
    top: usize = top_default,
    /// The share below which a path is hidden, in percent.
    hide_below: f64 = hide_below_default,
};

/// Reads the file at `path` and writes its summary to standard output. Writes the
/// warnings and errors to standard error. Returns the exit code.
pub fn run(
    /// The process.
    init: std.process.Init,
    /// The trace file.
    path: []const u8,
    options: Options,
    color: style.Modes,
) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const summary = readFile(arena, io, path) catch |err| {
        if (err == error.OutOfMemory or err == error.Canceled) return err;
        const text = try std.fmt.allocPrint(arena, " cannot read {s}: {s}\n", .{ path, describe(err) });
        try style.writeLabel(io, .stderr(), color.err, .failure, "error:", text);

        return 1;
    };
    std.mem.sort(stats.Row, summary.rows, options.order, stats.isRowBefore);

    var buffer: [4096]u8 = undefined;
    var stdout = Io.File.stdout().writerStreaming(io, &buffer);
    if (options.format == .text) {
        try writeReport(io, .{ .writer = &stdout.interface, .mode = color.out }, summary, options);
    } else {
        try data.write(arena, &stdout.interface, options.format, summary);
    }
    try stdout.interface.flush();

    var stderr = Io.File.stderr().writerStreaming(io, &buffer);
    try writeWarnings(.{ .writer = &stderr.interface, .mode = color.err }, summary);
    try stderr.interface.flush();

    return 0;
}

fn writeReport(io: Io, terminal: Io.Terminal, summary: stats.Summary, options: Options) !void {
    // A pipe has no window, so it gets the usual size.
    const window = try stdx.Io.Terminal.windowSizeOr(io, .stdout(), .standard);

    try report.write(terminal, summary, .{
        .top = options.top,
        .hide_below = options.hide_below,
        .width = std.math.clamp(window.columns, report.width_min, report.width_max),
    });
}

fn readFile(arena: std.mem.Allocator, io: Io, path: []const u8) !stats.Summary {
    const file = try Io.Dir.cwd().openFile(io, path, .{});
    defer file.close(io);
    var buffer: [128 * 1024]u8 = undefined;
    var reader = file.reader(io, &buffer);

    return stats.read(arena, &reader.interface, .fast) catch |err| {
        // The reader keeps the cause.
        if (err == error.ReadFailed) return reader.err.?;

        return err;
    };
}

fn describe(err: anyerror) []const u8 {
    return switch (err) {
        error.InvalidJson => "it is not JSON, and it holds no whole event",
        error.NotATrace => "it is not a trace: it has no array of events, or a count of lost events is wrong",
        error.ValueTooLong => "a name, path or number is too long",
        error.TooManySpans => "it has too many different spans",
        error.TooManyThreads => "it has too many threads",
        error.TooManyCounters => "it has too many different counters",
        else => @errorName(err),
    };
}

/// Writes why the totals can be wrong.
pub fn writeWarnings(terminal: Io.Terminal, summary: stats.Summary) !void {
    if (summary.footer.cut_line) |line| {
        try style.print(terminal, .warning, "warning:", .{});
        try terminal.writer.print(" the file is damaged or cut off at line {d}. " ++
            "Only the events before it are counted\n", .{line});
    }
    const skipped = summary.skipped;
    const lost = [_]struct { count: u64, text: []const u8 }{
        .{ .count = summary.footer.dropped_events, .text = "events were dropped, so the totals are low" },
        .{ .count = summary.footer.overwritten_events, .text = "events were overwritten, so the totals are low" },
        .{ .count = summary.closed_at_cut, .text = "open spans end at the last event of their thread" },
        .{ .count = skipped.invalid, .text = "events were skipped: a field is missing or wrong" },
        .{ .count = skipped.out_of_order, .text = "events were skipped: the time goes back" },
        .{ .count = skipped.unmatched, .text = "starts or ends were skipped: they have no partner" },
        .{ .count = skipped.overlapping, .text = "spans were skipped: they end after the span around them" },
        .{ .count = skipped.too_deep, .text = "spans were skipped: they are too deep" },
        .{ .count = skipped.other_phase, .text = "events were skipped: their ph is not supported" },
        .{ .count = summary.paths_cut, .text = "spans have no path of their own: there are too many paths" },
        .{ .count = summary.mixed_threads, .text = "threads have B and X events, so self time can be high" },
    };
    for (lost) |warning| {
        if (warning.count == 0) continue;
        try style.print(terminal, .warning, "warning:", .{});
        try terminal.writer.print(" {d} {s}\n", .{ warning.count, warning.text });
    }
}

test {
    _ = @import("export.zig");
    _ = @import("tests/trace_test.zig");
}
