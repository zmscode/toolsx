//! The text of `toolsx trace`. It reads no file and starts no program.

const std = @import("std");
const Io = std.Io;
const bench_report = @import("../bench/report.zig");
const stats = @import("stats.zig");
const style = @import("../style.zig");

/// The rows that the report shows without `--top`.
pub const top_default = 20;
/// The threads that the report shows.
const threads_shown_max = 16;
/// The longest spans that the report points to.
const pointers_max = 3;
/// The width of a bar, in columns.
const bar_width = 10;
/// The width of each time column.
const column_width = 9;
/// A name longer than this does not move the location of the other names.
const name_width_max = 40;
/// The share of all self time from which a span is the main cost, and large.
const hot_percent = 25;
const warm_percent = 10;

/// What the report shows.
pub const Options = struct {
    /// The most rows. 0 is all of them.
    top: usize = top_default,
};

/// Writes the totals, one line for each span, the threads and where to look.
pub fn write(
    /// Where the text goes, and its colour mode.
    terminal: Io.Terminal,
    /// The rows are in the order to show.
    summary: stats.Summary,
    options: Options,
) !void {
    var span_count: u64 = 0;
    var self_sum_ns: u64 = 0;
    for (summary.rows) |row| {
        span_count += row.count;
        self_sum_ns +|= row.self_ns;
    }
    try writeHeader(terminal, summary, span_count);
    if (summary.rows.len == 0) return;
    try writeTable(terminal, summary.rows, self_sum_ns, options);
    try writeThreads(terminal, summary);
    try writeLongest(terminal, summary.rows);
    try style.print(terminal, .note, "\nTimes are elapsed time, not CPU time. " ++
        "Self time includes the time that a span waits.\n", .{});
}

fn writeHeader(terminal: Io.Terminal, summary: stats.Summary, span_count: u64) !void {
    const writer = terminal.writer;
    try style.print(terminal, .heading, "trace  ", .{});
    try bench_report.writeDuration(writer, summary.elapsed_ns);
    try writer.print(" elapsed · threads: {d} · spans: {d}\n", .{ summary.thread_count, span_count });
    if (summary.elapsed_ns == 0 or summary.thread_count < 2) return;
    var busy_ns: u64 = 0;
    for (summary.threads) |thread| busy_ns +|= thread.busy_ns;
    try style.print(terminal, .heading, "busy   ", .{});
    try writer.print("{d:.1} of {d} threads are in a span, on average\n", .{
        ratio(busy_ns, summary.elapsed_ns), summary.thread_count,
    });
}

fn writeTable(
    terminal: Io.Terminal,
    rows: []const stats.Row,
    self_sum_ns: u64,
    options: Options,
) !void {
    const writer = terminal.writer;
    const shown = rows[0..if (options.top == 0) rows.len else @min(options.top, rows.len)];
    var name_width: usize = "span".len;
    for (shown) |row| name_width = @max(name_width, @min(textWidth(row.name), name_width_max));

    try writer.writeByte('\n');
    try style.print(terminal, .heading, "{s:>6}  {s:<10} {s:>9} {s:>9} {s:>9} {s:>9} {s:>9}  span", .{
        "self%", "", "self", "total", "count", "mean", "max",
    });
    try writer.writeByte('\n');
    for (shown) |row| try writeRow(terminal, row, self_sum_ns, name_width);
    if (shown.len < rows.len) {
        try style.print(terminal, .note, "{d} more rows. Show all with --top=0\n", .{rows.len - shown.len});
    }
}

fn writeRow(terminal: Io.Terminal, row: stats.Row, self_sum_ns: u64, name_width: usize) !void {
    const writer = terminal.writer;
    const percent = 100 * ratio(row.self_ns, self_sum_ns);
    const heat: ?Io.Terminal.Color = if (percent >= hot_percent)
        .red
    else if (percent >= warm_percent) .yellow else null;

    if (heat) |color| try terminal.setColor(color);
    try writer.print("{d:>5.1}%  ", .{percent});
    try writeBar(writer, percent / 100);
    try writeColumn(writer, row.self_ns);
    if (heat != null) try terminal.setColor(.reset);
    try writeColumn(writer, row.total_ns);
    try writer.print(" {d:>9}", .{row.count});
    try writeColumn(writer, row.meanNs());
    try writeColumn(writer, row.longest_ns);
    try writer.writeAll("  ");
    try terminal.setColor(.bold);
    try writeClean(writer, row.name);
    try terminal.setColor(.reset);
    if (row.file) |file| {
        try writer.splatByteAll(' ', 2 + name_width -| textWidth(row.name));
        try terminal.setColor(.dim);
        try writeClean(writer, file);
        try writer.print(":{d}", .{row.line});
        try terminal.setColor(.reset);
    }
    try writer.writeByte('\n');
}

/// How busy each thread was, so that a thread with little work shows.
fn writeThreads(terminal: Io.Terminal, summary: stats.Summary) !void {
    const writer = terminal.writer;
    if (summary.threads.len < 2 or summary.elapsed_ns == 0) return;
    try style.print(terminal, .heading, "\nthreads, by time in a span", .{});
    try writer.writeByte('\n');
    const shown = @min(summary.threads.len, threads_shown_max);
    for (summary.threads[0..shown]) |thread| {
        const share = ratio(thread.busy_ns, summary.elapsed_ns);
        try writer.print("{d:>5.1}%  ", .{100 * share});
        try terminal.setColor(.cyan);
        try writeBar(writer, share);
        try terminal.setColor(.reset);
        try writeColumn(writer, thread.busy_ns);
        try writer.print("  thread {d}\n", .{thread.thread_id});
    }
    if (shown < summary.threads.len) {
        try style.print(terminal, .note, "{d} more threads\n", .{summary.threads.len - shown});
    }
}

/// Where the longest span of each of the first rows is, to find it in a viewer.
fn writeLongest(terminal: Io.Terminal, rows: []const stats.Row) !void {
    const writer = terminal.writer;
    try style.print(terminal, .heading, "\nlongest spans of the top rows, to find in a viewer", .{});
    try writer.writeByte('\n');
    for (rows[0..@min(rows.len, pointers_max)]) |row| {
        try writer.writeAll("  ");
        try writeClean(writer, row.name);
        try writer.writeAll(": ");
        try bench_report.writeDuration(writer, row.longest_ns);
        try writer.writeAll(" at +");
        try bench_report.writeDuration(writer, row.longest_at_ns);
        try writer.print(", thread {d}\n", .{row.longest_thread});
    }
}

fn ratio(part: u64, whole: u64) f64 {
    if (whole == 0) return 0;

    return @as(f64, @floatFromInt(part)) / @as(f64, @floatFromInt(whole));
}

/// A bar of `share` of its width, in eighths of a column, with spaces after it.
fn writeBar(writer: *Io.Writer, share: f64) Io.Writer.Error!void {
    const parts = [_][]const u8{ "", "▏", "▎", "▍", "▌", "▋", "▊", "▉" };
    const eighths: usize = @intFromFloat(@round(std.math.clamp(share, 0, 1) * bar_width * 8));
    for (0..eighths / 8) |_| try writer.writeAll("█");
    try writer.writeAll(parts[eighths % 8]);
    try writer.splatByteAll(' ', bar_width - eighths / 8 - @intFromBool(eighths % 8 != 0));
}

/// Writes a time at the right of its column.
fn writeColumn(writer: *Io.Writer, ns: u64) Io.Writer.Error!void {
    var buffer: [32]u8 = undefined;
    var text: Io.Writer = .fixed(&buffer);
    // The longest time has fewer than 32 bytes.
    bench_report.writeDuration(&text, ns) catch unreachable;
    const written = text.buffered();
    try writer.splatByteAll(' ', 1 + column_width -| textWidth(written));
    try writer.writeAll(written);
}

/// The columns of a text, one for each code point.
fn textWidth(text: []const u8) usize {
    // A name from the file is correct UTF-8, and so is a time.
    return std.unicode.utf8CountCodepoints(text) catch text.len;
}

/// Writes text from the file. A control character becomes `?`, so that the file
/// cannot control the terminal.
fn writeClean(writer: *Io.Writer, text: []const u8) Io.Writer.Error!void {
    for (text) |byte| try writer.writeByte(if (std.ascii.isControl(byte)) '?' else byte);
}
