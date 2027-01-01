//! The totals of a trace file as JSON or ZON, for a program to read. It holds
//! each span, path, thread and counter, so it leaves out nothing that was read.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const events = @import("events.zig");
const stats = @import("stats.zig");
const Format = @import("config.zig").Format;

/// The totals of one span: one name at one location.
const Span = struct {
    name: []const u8,
    file: ?[]const u8,
    line: u32,
    count: u64,
    self_ns: u64,
    total_ns: u64,
    mean_ns: u64,
    longest_ns: u64,
    longest_at_ns: u64,
    longest_thread: i128,
};

/// Why the totals can be wrong.
const Problems = struct {
    cut_line: ?u64,
    dropped_events: u64,
    overwritten_events: u64,
    closed_at_cut: u64,
    paths_cut: u64,
    mixed_threads: u64,
    skipped: stats.Skipped,
};

/// The whole output.
const Document = struct {
    elapsed_ns: u64,
    thread_count: usize,
    spans: []const Span,
    paths: []const stats.Path,
    threads: []const stats.ThreadRow,
    counters: []const stats.Counter,
    problems: Problems,
};

/// Writes `summary` as JSON or ZON, with a new line at the end. The spans keep the
/// order of `summary.rows`.
///
/// ```zig
/// try data.write(arena, writer, .zon, summary);
/// ```
///
/// Errors:
/// - `error.OutOfMemory`: no memory for the list of spans.
/// - `error.WriteFailed`: the output failed.
pub fn write(
    /// Holds the list of spans. The caller frees it.
    arena: Allocator,
    /// Gets the text.
    writer: *Io.Writer,
    /// `.json` or `.zon`. The report writes `.text`.
    format: Format,
    /// The totals of the file.
    summary: stats.Summary,
) (Allocator.Error || Io.Writer.Error)!void {
    std.debug.assert(format != .text);
    const document = try documentOf(arena, summary);
    if (format == .json) {
        try std.json.Stringify.value(document, .{ .whitespace = .indent_2 }, writer);
    } else {
        try std.zon.stringify.serialize(document, .{}, writer);
    }
    try writer.writeByte('\n');
}

fn documentOf(arena: Allocator, summary: stats.Summary) Allocator.Error!Document {
    const spans = try arena.alloc(Span, summary.rows.len);
    for (spans, summary.rows) |*span, row| span.* = .{
        .name = row.name,
        .file = row.file,
        .line = row.line,
        .count = row.count,
        .self_ns = row.self_ns,
        .total_ns = row.total_ns,
        .mean_ns = row.meanNs(),
        .longest_ns = row.longest_ns,
        .longest_at_ns = row.longest_at_ns,
        .longest_thread = row.longest_thread,
    };
    const footer: events.Footer = summary.footer;

    return .{
        .elapsed_ns = summary.elapsed_ns,
        .thread_count = summary.thread_count,
        .spans = spans,
        .paths = summary.paths,
        .threads = summary.threads,
        .counters = summary.counters,
        .problems = .{
            .cut_line = footer.cut_line,
            .dropped_events = footer.dropped_events,
            .overwritten_events = footer.overwritten_events,
            .closed_at_cut = summary.closed_at_cut,
            .paths_cut = summary.paths_cut,
            .mixed_threads = summary.mixed_threads,
            .skipped = summary.skipped,
        },
    };
}

test {
    _ = @import("tests/export_test.zig");
}
