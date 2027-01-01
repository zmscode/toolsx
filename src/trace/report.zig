//! The text of `toolsx trace`. It reads no file and starts no program.

const std = @import("std");
const Io = std.Io;
const stdx = @import("stdx");
const bench_report = @import("../bench/report.zig");
const stats = @import("stats.zig");

const draw = stdx.Io.Terminal.draw;
const Style = stdx.Io.Terminal.Style;
const writeStyled = stdx.Io.Terminal.writeStyled;

/// The rows that the report shows without `--top`.
pub const top_default = 20;
/// The share of all time in spans below which a path is hidden, in percent.
pub const hide_below_default = 1;
/// The narrowest and the widest rules and box, in cells.
pub const width_min = 72;
pub const width_max = 100;
/// The most paths that the report shows, unless it shows all rows.
const paths_shown_max = 30;
/// A deeper path does not move more to the right.
const indent_depth_max = 24;
/// The threads that the report shows.
const threads_shown_max = 16;
/// The longest spans that the report points to.
const pointers_max = 3;
/// The cells of a bar.
const bar_width = 12;
/// The width of each time column.
const column_width = 9;
/// A name longer than this does not move what is after the other names.
const name_width_max = 40;
/// The share of all self time from which a span is the main cost, and large.
const hot_percent = 25;
const warm_percent = 10;

/// A bar in eighths of a cell, with dots where it is empty.
const bar_fill: draw.Fill = .{ .full = draw.Fill.blocks.full, .empty = "·", .partial = draw.Fill.blocks.partial };

const dim: Style = .{ .dim = true };
const bold: Style = .{ .bold = true };
const red: Style = .{ .foreground = .{ .basic = .red }, .bold = true };
const yellow: Style = .{ .foreground = .{ .basic = .yellow }, .bold = true };
const green: Style = .{ .foreground = .{ .basic = .green }, .bold = true };
const cyan: Style = .{ .foreground = .{ .basic = .cyan }, .bold = true };
const magenta: Style = .{ .foreground = .{ .basic = .magenta }, .bold = true };
const blue: Style = .{ .foreground = .{ .basic = .blue } };
const tree: Style = .{ .foreground = .{ .basic = .cyan } };
/// A longest span this many times the mean is a rare slow case.
const spike_ratio = 4;
/// The share of the time from which a thread is busy, and from which it is not idle.
const busy_percent = 75;
const idle_percent = 40;

/// What the report shows.
pub const Options = struct {
    /// The most rows. 0 is all of them.
    top: usize = top_default,
    /// The share below which a path is hidden, in percent.
    hide_below: f64 = hide_below_default,
    /// The cells of the rules and the box.
    width: u16 = width_max,
};

/// Writes the totals, one line for each span, the paths, the counters, the
/// threads and where to look.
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
    try writeHeader(terminal, summary, span_count, options.width);
    if (summary.rows.len == 0) return writeCounters(terminal, summary, options);
    try writeTable(terminal, summary.rows, self_sum_ns, options);
    try writePaths(terminal, summary.paths, self_sum_ns, options);
    try writeCounters(terminal, summary, options);
    try writeThreads(terminal, summary, options.width);
    try writeLongest(terminal, summary.rows, options.width);
    try terminal.writer.writeByte('\n');
    try writeStyled(terminal, dim, "Times are elapsed time, not CPU time. " ++
        "Self time includes the time that a span waits.");
    try terminal.writer.writeByte('\n');
}

/// A box with the totals of the whole trace.
fn writeHeader(terminal: Io.Terminal, summary: stats.Summary, span_count: u64, width: u16) !void {
    const box: draw.Box = .{ .width = width, .style = tree, .title_style = magenta };
    var buffer: [256]u8 = undefined;
    var line: Io.Writer = .fixed(&buffer);
    try bench_report.writeDuration(&line, summary.elapsed_ns);
    try line.print(" elapsed   threads: {d}   spans: {d}", .{ summary.thread_count, span_count });
    try box.top(terminal, "toolsx trace");
    try box.row(terminal, line.buffered());
    if (summary.elapsed_ns > 0 and summary.thread_count > 1) {
        var busy_ns: u64 = 0;
        for (summary.threads) |thread| busy_ns +|= thread.busy_ns;
        line = .fixed(&buffer);
        try line.print("{d:.1} of {d} threads are in a span, on average", .{
            ratio(busy_ns, summary.elapsed_ns), summary.thread_count,
        });
        try box.row(terminal, line.buffered());
    }
    try box.bottom(terminal);
}

/// A blank line and a line across the output with the title of a part.
fn writeSection(terminal: Io.Terminal, width: u16, title: []const u8, colour: Style) !void {
    try terminal.writer.writeByte('\n');
    try draw.writeRule(terminal, width, .{ .title = title, .style = blue, .title_style = colour });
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
    for (shown) |row| name_width = @max(name_width, @min(draw.textWidth(row.name), name_width_max));

    try writeSection(terminal, options.width, "spans", cyan);
    var buffer: [128]u8 = undefined;
    const titles = try std.fmt.bufPrint(&buffer, "{s:>6}  {s:<12} {s:>9} {s:>9} {s:>9} {s:>9} {s:>9}  span", .{
        "self%", "", "self", "total", "count", "mean", "max",
    });
    try writeStyled(terminal, bold, titles);
    try writer.writeByte('\n');
    for (shown) |row| try writeRow(terminal, row, self_sum_ns, name_width);
    if (shown.len < rows.len) {
        var more: [64]u8 = undefined;
        const text = try std.fmt.bufPrint(&more, "{d} more rows. Show all with --top=0", .{rows.len - shown.len});
        try writeStyled(terminal, dim, text);
        try writer.writeByte('\n');
    }
}

fn writeRow(terminal: Io.Terminal, row: stats.Row, self_sum_ns: u64, name_width: usize) !void {
    const writer = terminal.writer;
    const percent = 100 * ratio(row.self_ns, self_sum_ns);
    const heat = heatOf(percent);

    try writeShare(terminal, percent, heat);
    try writer.writeAll("  ");
    try draw.writeProgressBar(terminal, percent / 100, .{
        .width = bar_width,
        .fill = bar_fill,
        .style = heat orelse cyan,
        .empty_style = dim,
    });
    if (heat) |style| try setForeground(terminal, style);
    try writeColumn(writer, row.self_ns);
    try terminal.setColor(.reset);
    try writeColumn(writer, row.total_ns);
    try writer.print(" {d:>9}", .{row.count});
    try writeColumn(writer, row.meanNs());
    const spike = row.count > 1 and row.longest_ns / spike_ratio >= row.meanNs();
    if (spike) try setForeground(terminal, magenta);
    try writeColumn(writer, row.longest_ns);
    try terminal.setColor(.reset);
    try writer.writeAll("  ");
    try writeName(terminal, row.name, heat);
    if (row.file) |file| {
        try writer.splatByteAll(' ', 2 + name_width -| draw.textWidth(row.name));
        try writeLocation(terminal, file, row.line);
    }
    try writer.writeByte('\n');
}

/// The chains of spans that take the most time, as a tree. With no span inside
/// another, the table says the same, so it writes nothing.
fn writePaths(
    terminal: Io.Terminal,
    paths: []const stats.Path,
    self_sum_ns: u64,
    options: Options,
) !void {
    const writer = terminal.writer;
    for (paths) |path| {
        if (path.depth > 0) break;
    } else return;
    try writeSection(terminal, options.width, "hot paths, by share of all time in spans", magenta);
    try writeStyled(terminal, bold, "total%  self%      total  path");
    try writer.writeByte('\n');
    const shown_max: usize = if (options.top == 0) paths.len else paths_shown_max;
    const least_ns = options.hide_below / 100 * @as(f64, @floatFromInt(self_sum_ns));
    // Tells, for each level, if the tree has one more branch below.
    var more: [indent_depth_max + 1]bool = @splat(false);
    var shown: usize = 0;
    for (paths, 0..) |path, index| {
        // A path is never larger than its parent, so this hides a whole branch.
        if (@as(f64, @floatFromInt(path.total_ns)) < least_ns) continue;
        if (shown == shown_max) break;
        shown += 1;
        const depth = @min(path.depth, indent_depth_max);
        more[depth] = hasSibling(paths[index..], least_ns);
        try writeShare(terminal, 100 * ratio(path.total_ns, self_sum_ns), null);
        try writer.writeByte(' ');
        const self_percent = 100 * ratio(path.self_ns, self_sum_ns);
        try writeShare(terminal, self_percent, heatOf(self_percent));
        try writeColumn(writer, path.total_ns);
        try writer.writeAll("  ");
        try writeBranch(terminal, more[0 .. depth + 1]);
        try writeName(terminal, path.name, heatOf(self_percent));
        if (path.recursive) try writeStyled(terminal, dim, " (recursive)");
        if (path.file) |file| {
            try writer.writeAll("  ");
            try writeLocation(terminal, file, path.line);
        }
        try writer.writeByte('\n');
    }
    if (shown < paths.len) {
        var buffer: [96]u8 = undefined;
        const text = try std.fmt.bufPrint(&buffer, "{d} paths are hidden. Show more with --hide-below=0 --top=0", .{
            paths.len - shown,
        });
        try writeStyled(terminal, dim, text);
        try writer.writeByte('\n');
    }
}

/// Tells if a path after the first of `paths` is a sibling of it that shows.
fn hasSibling(paths: []const stats.Path, least_ns: f64) bool {
    const depth = paths[0].depth;
    for (paths[1..]) |path| {
        if (path.depth < depth) return false;
        if (path.depth == depth and @as(f64, @floatFromInt(path.total_ns)) >= least_ns) return true;
    }

    return false;
}

/// The lines of the tree before a name. `more` has one item for each level, and
/// the first level has no line.
fn writeBranch(terminal: Io.Terminal, more: []const bool) !void {
    if (more.len < 2) return;
    for (more[1 .. more.len - 1]) |goes_on| try writeStyled(terminal, tree, if (goes_on) "│  " else "   ");
    try writeStyled(terminal, tree, if (more[more.len - 1]) "├─ " else "└─ ");
}

/// The values of each counter, and where its peak was.
fn writeCounters(terminal: Io.Terminal, summary: stats.Summary, options: Options) !void {
    const writer = terminal.writer;
    const counters = summary.counters;
    if (counters.len == 0) return;
    const shown = counters[0..if (options.top == 0) counters.len else @min(options.top, counters.len)];
    try writeSection(terminal, options.width, "counters", green);
    var buffer: [128]u8 = undefined;
    const titles = try std.fmt.bufPrint(&buffer, "{s:>12} {s:>12} {s:>12} {s:>12} {s:>9}  counter", .{
        "start", "min", "peak", "end", "samples",
    });
    try writeStyled(terminal, bold, titles);
    try writer.writeByte('\n');
    for (shown) |counter| try writeCounter(terminal, counter);
    if (shown.len < counters.len) {
        var more: [64]u8 = undefined;
        const text = try std.fmt.bufPrint(&more, "{d} more counters. Show all with --top=0", .{
            counters.len - shown.len,
        });
        try writeStyled(terminal, dim, text);
        try writer.writeByte('\n');
    }
    if (summary.footer.dropped_events > 0 or summary.footer.overwritten_events > 0) {
        try writeStyled(terminal, dim, "Events were lost, so a start, a min or a peak can be wrong.");
        try writer.writeByte('\n');
    }
}

/// The line of the values of one counter, then the line of its peak.
fn writeCounter(terminal: Io.Terminal, counter: stats.Counter) !void {
    const writer = terminal.writer;
    try writer.print("{d:>12} {d:>12} ", .{ counter.start, counter.lowest });
    try terminal.setColor(.bold);
    try writer.print("{d:>12}", .{counter.peak});
    try terminal.setColor(.reset);
    try writer.print(" {d:>12} {d:>9}  ", .{ counter.end, counter.sample_count });
    try writeName(terminal, counter.name, null);
    if (counter.series.len > 0) {
        try writer.writeByte('.');
        try writeClean(writer, counter.series);
    }
    try writer.writeAll("\n    peak at ");
    try writer.writeByte(if (counter.peak_at_ns < 0) '-' else '+');
    try bench_report.writeDuration(writer, @abs(counter.peak_at_ns));
    try writer.print(", thread {d}", .{counter.peak_thread});
    for (counter.peak_spans, 0..) |span, index| {
        try writer.writeAll(if (index == 0) ", in " else " › ");
        try writeClean(writer, span);
    }
    try writer.writeByte('\n');
}

/// How busy each thread was, so that a thread with little work shows.
fn writeThreads(terminal: Io.Terminal, summary: stats.Summary, width: u16) !void {
    const writer = terminal.writer;
    if (summary.threads.len < 2 or summary.elapsed_ns == 0) return;
    try writeSection(terminal, width, "threads, by time in a span", green);
    const shown = @min(summary.threads.len, threads_shown_max);
    for (summary.threads[0..shown]) |thread| {
        const share = ratio(thread.busy_ns, summary.elapsed_ns);
        try writeShare(terminal, 100 * share, null);
        try writer.writeAll("  ");
        try draw.writeProgressBar(terminal, share, .{
            .width = 2 * bar_width,
            .fill = bar_fill,
            .style = loadOf(100 * share),
            .empty_style = dim,
        });
        try writeColumn(writer, thread.busy_ns);
        try writer.print("  thread {d}\n", .{thread.thread_id});
    }
    if (shown < summary.threads.len) try writer.print("{d} more threads\n", .{summary.threads.len - shown});
}

/// The look of the share of the time that a thread was busy. A low one shows work
/// that is not spread.
fn loadOf(percent: f64) Style {
    if (percent >= busy_percent) return green;

    return if (percent >= idle_percent) yellow else red;
}

/// Where the longest span of each of the first rows is, to find it in a viewer.
fn writeLongest(terminal: Io.Terminal, rows: []const stats.Row, width: u16) !void {
    const writer = terminal.writer;
    const shown = rows[0..@min(rows.len, pointers_max)];
    var name_width: usize = 0;
    for (shown) |row| name_width = @max(name_width, @min(draw.textWidth(row.name), name_width_max));
    try writeSection(terminal, width, "longest spans of the top rows, to find in a viewer", yellow);
    for (shown) |row| {
        try writeName(terminal, row.name, null);
        try writer.splatByteAll(' ', name_width -| draw.textWidth(row.name));
        try writeColumn(writer, row.longest_ns);
        try writer.writeAll("  at +");
        try bench_report.writeDuration(writer, row.longest_at_ns);
        try writer.print(", thread {d}\n", .{row.longest_thread});
    }
}

fn ratio(part: u64, whole: u64) f64 {
    if (whole == 0) return 0;

    return @as(f64, @floatFromInt(part)) / @as(f64, @floatFromInt(whole));
}

/// The look of a share of self time, in percent. Null for a small one.
fn heatOf(percent: f64) ?Style {
    if (percent >= hot_percent) return .{ .foreground = .{ .basic = .red }, .bold = true };

    return if (percent >= warm_percent) .{ .foreground = .{ .basic = .yellow }, .bold = true } else null;
}

fn writeShare(terminal: Io.Terminal, percent: f64, style: ?Style) !void {
    var buffer: [32]u8 = undefined;
    // A share of one trace is at most a few hundred percent.
    const text = std.fmt.bufPrint(&buffer, "{d:>5.1}%", .{percent}) catch unreachable;
    try writeStyled(terminal, style orelse .{}, text);
}

/// Sets the colour of the text that follows to the red or the yellow of a style.
fn setForeground(terminal: Io.Terminal, style: Style) !void {
    const basic = style.foreground.basic;
    const colour: Io.Terminal.Color = if (basic == .red) .red else if (basic == .magenta) .magenta else .yellow;
    try terminal.setColor(colour);
}

/// Writes a name in bold, with the colour of its heat.
fn writeName(terminal: Io.Terminal, name: []const u8, heat: ?Style) !void {
    try terminal.setColor(.bold);
    if (heat) |style| try setForeground(terminal, style);
    try writeClean(terminal.writer, name);
    try terminal.setColor(.reset);
}

fn writeLocation(terminal: Io.Terminal, path: []const u8, line: u32) !void {
    try terminal.setColor(.blue);
    try writeClean(terminal.writer, path);
    try terminal.writer.print(":{d}", .{line});
    try terminal.setColor(.reset);
}

/// Writes a time at the right of its column.
fn writeColumn(writer: *Io.Writer, ns: u64) Io.Writer.Error!void {
    var buffer: [32]u8 = undefined;
    var text: Io.Writer = .fixed(&buffer);
    // The longest time has fewer than 32 bytes.
    bench_report.writeDuration(&text, ns) catch unreachable;
    const written = text.buffered();
    try writer.splatByteAll(' ', 1 + column_width -| draw.textWidth(written));
    try writer.writeAll(written);
}

/// Writes text from the file. A control character becomes `?`, so that the file
/// cannot control the terminal.
fn writeClean(writer: *Io.Writer, text: []const u8) Io.Writer.Error!void {
    for (text) |byte| try writer.writeByte(if (std.ascii.isControl(byte)) '?' else byte);
}
