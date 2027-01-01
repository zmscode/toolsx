//! The span totals of a trace file. It keeps the open spans and one row for each
//! span, and no tree of the file.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const events = @import("events.zig");
const paths_module = @import("paths.zig");
const Paths = paths_module.Paths;
const counters_module = @import("counters.zig");
const Counters = counters_module.Counters;

/// The most spans open inside each other on one thread. Deeper spans are left out.
pub const depth_max = 4096;
/// The most different spans, each with its own name, file and line.
pub const rows_max = 64 * 1024;
/// The most threads.
pub const threads_max = 64 * 1024;

/// The totals of one span: one name at one location.
pub const Row = struct {
    name: []const u8,
    /// The source file of the call, or null when the trace does not tell it.
    file: ?[]const u8,
    /// The line in `file`, or 0.
    line: u32,
    /// The number of spans.
    count: u64 = 0,
    /// The time with at least one span of this row open, summed over threads. A
    /// span inside a span of the same row adds nothing.
    total_ns: u64 = 0,
    /// The sum of the lengths of all spans, for the mean.
    length_sum_ns: u64 = 0,
    /// The time of the spans without their child spans.
    self_ns: u64 = 0,
    /// The longest span.
    longest_ns: u64 = 0,
    /// The start of the longest span, from the start of the first span.
    longest_at_ns: u64 = 0,
    /// The thread of the longest span.
    longest_thread: i128 = 0,

    pub fn meanNs(row: Row) u64 {
        return row.length_sum_ns / @max(row.count, 1);
    }
};

/// The spans of one thread.
pub const ThreadRow = struct {
    thread_id: i128,
    /// The time with at least one span open.
    busy_ns: u64,
};

/// A chain of spans. The names are those of the innermost span.
pub const Path = struct {
    name: []const u8,
    file: ?[]const u8,
    line: u32,
    /// The number of spans around it in the chain.
    depth: u32,
    total_ns: u64,
    self_ns: u64,
    /// It holds spans inside spans of the same name and location.
    recursive: bool = false,
};

/// One counter, such as the live bytes of a heap.
pub const Counter = struct {
    /// The name of the counter.
    name: []const u8,
    /// The key in `args`, or empty for `value`.
    series: []const u8 = "",
    /// The process of the counter.
    process_id: i128 = 0,
    /// The number of samples.
    sample_count: u64,
    /// The first value by time.
    start: f64,
    /// The lowest value.
    lowest: f64,
    /// The highest value.
    peak: f64,
    /// The last value by time.
    end: f64,
    /// When the peak was, from the start of the first span. It is negative for a
    /// peak before that span.
    peak_at_ns: i64 = 0,
    /// The thread that recorded the peak.
    peak_thread: i128 = 0,
    /// The spans open on that thread at the peak, the outermost first. It is
    /// empty for complete events, which have no order.
    peak_spans: []const []const u8 = &.{},
};

/// The events that are left out, because the file is damaged or from another tool.
pub const Skipped = struct {
    /// Events that lack a field, or have a field of the wrong type.
    invalid: u64 = 0,
    /// Events with a time before an earlier event of the same thread.
    out_of_order: u64 = 0,
    /// Starts with no end, and ends with no start.
    unmatched: u64 = 0,
    /// Complete events that end after the span around them.
    overlapping: u64 = 0,
    /// Spans inside more than `depth_max` others.
    too_deep: u64 = 0,
    /// Events with a phase that is not B, E, X, i, C or M.
    other_phase: u64 = 0,
};

/// What a trace file says.
pub const Summary = struct {
    /// One row for each span, the largest self time first.
    rows: []Row,
    /// The chains of spans, as a tree.
    paths: []const Path = &.{},
    /// Spans with no path of their own, because there are too many paths.
    paths_cut: u64 = 0,
    /// The counters, by name.
    counters: []const Counter = &.{},
    /// The threads with a span, the busiest first.
    threads: []const ThreadRow = &.{},
    /// The number of threads with a B, E, X, i or C event.
    thread_count: usize,
    /// The time from the start of the first span to the end of the last one.
    elapsed_ns: u64 = 0,
    footer: events.Footer = .{},
    skipped: Skipped = .{},
    /// Spans with no end in a cut file. They end at the last event of the thread.
    closed_at_cut: u64 = 0,
    /// Threads with both B or E events and X events. Their self times can be high.
    mixed_threads: u64 = 0,
};

pub const ReadError = events.ReadError || error{
    /// The file has more than `rows_max` different spans.
    TooManySpans,
    /// The file has more than `threads_max` threads.
    TooManyThreads,
    /// The file has more than `counters.counters_max` counters.
    TooManyCounters,
};

/// Reads a whole trace file and adds up its spans.
///
/// ```zig
/// var reader: std.Io.Reader = .fixed(text);
/// const summary = try stats.read(arena, &reader, .fast);
/// ```
///
/// An event that cannot be used is counted in `Summary.skipped`, and is not an
/// error. A file that stops being JSON gives the spans before that line, and
/// `Summary.footer.cut_line`.
///
/// Errors:
/// - Those of `ReadError`, each with its cause there.
pub fn read(
    /// Holds the result and the work. The caller frees it.
    arena: Allocator,
    /// The text of the file.
    input: *Io.Reader,
    mode: events.Mode,
) ReadError!Summary {
    var builder: Builder = .{ .arena = arena };
    const footer = try events.read(arena, input, mode, &builder);

    return builder.finish(footer);
}

const ThreadId = struct { process_id: i128, thread_id: i128 };

/// A span with a start and no end.
const Open = struct {
    row: u32,
    path: u32,
    start_ns: i64,
    /// The time of the child spans that ended.
    child_ns: u64 = 0,
    /// A span of the same row is around this one.
    nested: bool = false,
};

/// A complete event.
const Complete = struct { row: u32, start_ns: i64, length_ns: u64 };

const Thread = struct {
    open: std.ArrayList(Open) = .empty,
    complete: std.ArrayList(Complete) = .empty,
    /// The open spans that are too deep for `open`.
    hidden: u64 = 0,
    /// The time of the last B or E event that was used.
    last_ns: i64 = std.math.minInt(i64),
    busy_ns: u64 = 0,
    has_pairs: bool = false,
};

/// A span that ended.
const Span = struct {
    row: u32,
    path: u32,
    start_ns: i64,
    length_ns: u64,
    child_ns: u64,
    nested: bool,
};

const RowKey = struct { name: []const u8, file: ?[]const u8, line: u32 };

const RowContext = struct {
    pub fn hash(_: RowContext, key: RowKey) u32 {
        var hasher: std.hash.Wyhash = .init(key.line);
        std.hash.autoHash(&hasher, key.name.len);
        hasher.update(key.name);
        hasher.update(key.file orelse "");

        return @truncate(hasher.final());
    }

    pub fn eql(_: RowContext, a: RowKey, b: RowKey, _: usize) bool {
        if (a.line != b.line or !std.mem.eql(u8, a.name, b.name)) return false;
        if (a.file == null or b.file == null) return a.file == null and b.file == null;

        return std.mem.eql(u8, a.file.?, b.file.?);
    }
};

/// Gets the events and builds the rows.
const Builder = struct {
    arena: Allocator,
    rows: std.ArrayHashMapUnmanaged(RowKey, Row, RowContext, true) = .empty,
    threads: std.AutoArrayHashMapUnmanaged(ThreadId, Thread) = .empty,
    /// The thread of the last event. Most events have the same one as the last.
    recent: ?struct { id: ThreadId, index: usize } = null,
    skipped: Skipped = .{},
    first_ns: i64 = std.math.maxInt(i64),
    last_ns: i64 = std.math.minInt(i64),
    closed_at_cut: u64 = 0,
    paths: Paths = .{},
    counters: Counters = .{},

    /// Counts an item that is not an event.
    pub fn reject(builder: *Builder) void {
        builder.skipped.invalid += 1;
    }

    pub fn add(builder: *Builder, event: events.Event) (Allocator.Error || ReadError)!void {
        const phase = event.phase orelse return builder.reject();
        switch (phase) {
            'B', 'E', 'X', 'i', 'C' => {},
            // Metadata, such as the name of a thread.
            'M' => return,
            // lint:allow switch_else: the format has many phases
            else => {
                builder.skipped.other_phase += 1;
                return;
            },
        }
        const time_ns = event.time_ns orelse return builder.reject();
        const thread_id = event.thread_id orelse return builder.reject();
        const nameless = (phase == 'B' or phase == 'X') and event.name == null;
        if (event.invalid or nameless) return builder.reject();
        const thread = try builder.findThread(.{
            .process_id = event.process_id orelse 0,
            .thread_id = thread_id,
        });
        if (phase == 'X') return builder.addComplete(thread, event, time_ns);
        if (phase == 'C') return builder.count(thread, event, time_ns);
        if (phase != 'B' and phase != 'E') return;
        // With times in order, the child spans of a span are inside it and apart.
        if (time_ns < thread.last_ns) {
            builder.skipped.out_of_order += 1;
            return;
        }
        thread.last_ns = time_ns;
        thread.has_pairs = true;
        if (phase == 'B') return builder.begin(thread, event, time_ns);
        builder.end(thread, event.name, time_ns);
    }

    /// Adds the values of a counter event.
    fn count(builder: *Builder, thread: *const Thread, event: events.Event, time_ns: i64) ReadError!void {
        const name = event.name orelse return builder.reject();
        if (event.numbers.len == 0) return builder.reject();
        const index = thread - builder.threads.values().ptr;
        const id = builder.threads.keys()[index];
        for (event.numbers) |number| {
            const series = if (std.mem.eql(u8, number.key, "value")) "" else number.key;
            try builder.counters.add(builder.arena, .{
                .process_id = id.process_id,
                .name = name,
                .series = series,
            }, .{
                .time_ns = time_ns,
                .thread_id = id.thread_id,
                .path = if (thread.open.getLastOrNull()) |span| span.path else paths_module.none,
                .value = number.value,
            });
        }
    }

    fn findThread(builder: *Builder, id: ThreadId) ReadError!*Thread {
        if (builder.recent) |recent| {
            if (recent.id.thread_id == id.thread_id and recent.id.process_id == id.process_id) {
                return &builder.threads.values()[recent.index];
            }
        }
        const entry = try builder.threads.getOrPut(builder.arena, id);
        if (!entry.found_existing) {
            if (builder.threads.count() > threads_max) return error.TooManyThreads;
            entry.value_ptr.* = .{};
        }
        builder.recent = .{ .id = id, .index = entry.index };

        return entry.value_ptr;
    }

    /// The index of the row of the span of `event`. A new row gets its own copy
    /// of the strings.
    fn findRow(builder: *Builder, event: events.Event) ReadError!u32 {
        const key: RowKey = .{ .name = event.name.?, .file = event.file, .line = event.line };
        const entry = try builder.rows.getOrPut(builder.arena, key);
        if (!entry.found_existing) {
            if (builder.rows.count() > rows_max) return error.TooManySpans;
            const name = try builder.arena.dupe(u8, key.name);
            const file = if (key.file) |path| try builder.arena.dupe(u8, path) else null;
            entry.key_ptr.* = .{ .name = name, .file = file, .line = key.line };
            entry.value_ptr.* = .{ .name = name, .file = file, .line = key.line };
        }

        return @intCast(entry.index);
    }

    fn begin(builder: *Builder, thread: *Thread, event: events.Event, time_ns: i64) ReadError!void {
        if (thread.open.items.len == depth_max) {
            thread.hidden += 1;
            builder.skipped.too_deep += 1;
            return;
        }
        const row = try builder.findRow(event);
        const outer = pathOfRow(thread.open.items, row);
        const around = if (thread.open.getLastOrNull()) |span| span.path else paths_module.none;
        try thread.open.append(builder.arena, .{
            .row = row,
            .path = outer orelse try builder.paths.child(builder.arena, around, row),
            .start_ns = time_ns,
            .nested = outer != null,
        });
    }

    fn addComplete(builder: *Builder, thread: *Thread, event: events.Event, time_ns: i64) ReadError!void {
        const length_ns = event.duration_ns orelse return builder.reject();
        if (length_ns < 0) return builder.reject();
        try thread.complete.append(builder.arena, .{
            .row = try builder.findRow(event),
            .start_ns = time_ns,
            .length_ns = @intCast(length_ns),
        });
    }

    /// Ends the innermost span with `name`, or the innermost one for no name. The
    /// spans inside it have no end, so they are left out.
    fn end(builder: *Builder, thread: *Thread, name: ?[]const u8, time_ns: i64) void {
        if (thread.hidden > 0) {
            thread.hidden -= 1;
            return;
        }
        const index = builder.findOpen(thread.open.items, name) orelse {
            builder.skipped.unmatched += 1;
            return;
        };
        // The child spans of a span that is left out stay child spans of its parent.
        while (thread.open.items.len > index + 1) {
            const inner = thread.open.pop().?;
            thread.open.items[thread.open.items.len - 1].child_ns +|= inner.child_ns;
            builder.skipped.unmatched += 1;
        }
        builder.close(thread, time_ns);
    }

    /// Ends the innermost open span at `time_ns`.
    fn close(builder: *Builder, thread: *Thread, time_ns: i64) void {
        const span = thread.open.pop().?;
        const length_ns: u64 = @intCast(time_ns - span.start_ns);
        const thread_id = builder.threadIdOf(thread);
        builder.record(thread_id, .{
            .row = span.row,
            .path = span.path,
            .start_ns = span.start_ns,
            .length_ns = length_ns,
            .child_ns = span.child_ns,
            .nested = span.nested,
        });
        if (thread.open.items.len > 0) {
            thread.open.items[thread.open.items.len - 1].child_ns +|= length_ns;
        } else thread.busy_ns +|= length_ns;
    }

    fn threadIdOf(builder: *const Builder, thread: *const Thread) i128 {
        const index = thread - builder.threads.values().ptr;

        return builder.threads.keys()[index].thread_id;
    }

    /// Adds one span to its row.
    fn record(builder: *Builder, thread_id: i128, span: Span) void {
        std.debug.assert(span.child_ns <= span.length_ns);
        const row = &builder.rows.values()[span.row];
        row.count += 1;
        if (!span.nested) row.total_ns +|= span.length_ns;
        row.length_sum_ns +|= span.length_ns;
        row.self_ns +|= span.length_ns - span.child_ns;
        builder.paths.record(span.path, .{
            .length_ns = span.length_ns,
            .self_ns = span.length_ns - span.child_ns,
            .nested = span.nested,
        });
        if (span.length_ns >= row.longest_ns) {
            row.longest_ns = span.length_ns;
            // `finish` makes it relative to the first span.
            row.longest_at_ns = @bitCast(span.start_ns);
            row.longest_thread = thread_id;
        }
        builder.first_ns = @min(builder.first_ns, span.start_ns);
        builder.last_ns = @max(builder.last_ns, span.start_ns +| @as(i64, @intCast(span.length_ns)));
    }

    fn findOpen(builder: *const Builder, open: []const Open, name: ?[]const u8) ?usize {
        var index = open.len;
        while (index > 0) {
            index -= 1;
            const wanted = name orelse return index;
            if (std.mem.eql(u8, builder.rows.keys()[open[index].row].name, wanted)) return index;
        }

        return null;
    }

    /// Nests the complete events of one thread, which can be in any order.
    fn nestComplete(builder: *Builder, thread: *Thread) ReadError!void {
        std.mem.sort(Complete, thread.complete.items, {}, isOutside);
        const thread_id = builder.threadIdOf(thread);
        var stack: std.ArrayList(Span) = .empty;
        for (thread.complete.items) |next| {
            builder.closeBefore(thread_id, &stack, next.start_ns);
            if (stack.items.len > 0) {
                const outer = &stack.items[stack.items.len - 1];
                if (endOf(next.start_ns, next.length_ns) > endOf(outer.start_ns, outer.length_ns)) {
                    builder.skipped.overlapping += 1;
                    continue;
                }
                if (stack.items.len == depth_max) {
                    builder.skipped.too_deep += 1;
                    continue;
                }
                outer.child_ns +|= next.length_ns;
            } else thread.busy_ns +|= next.length_ns;
            const same = pathOfRow(stack.items, next.row);
            const around = if (stack.getLastOrNull()) |span| span.path else paths_module.none;
            try stack.append(builder.arena, .{
                .row = next.row,
                .path = same orelse try builder.paths.child(builder.arena, around, next.row),
                .start_ns = next.start_ns,
                .length_ns = next.length_ns,
                .child_ns = 0,
                .nested = same != null,
            });
        }
        builder.closeBefore(thread_id, &stack, std.math.maxInt(i64));
    }

    /// Records the spans of `stack` that end at `time_ns` or before.
    fn closeBefore(
        builder: *Builder,
        thread_id: i128,
        stack: *std.ArrayList(Span),
        time_ns: i64,
    ) void {
        while (stack.getLastOrNull()) |span| {
            if (endOf(span.start_ns, span.length_ns) > time_ns) return;
            builder.record(thread_id, stack.pop().?);
        }
    }

    /// Ends or leaves out the spans that are still open.
    fn finishPairs(builder: *Builder, thread: *Thread, cut: bool) void {
        if (cut) {
            while (thread.open.items.len > 0) {
                builder.closed_at_cut += 1;
                builder.close(thread, thread.last_ns);
            }
            return;
        }
        builder.skipped.unmatched += thread.open.items.len;
        // Their ended child spans still used the thread.
        for (thread.open.items) |span| thread.busy_ns +|= span.child_ns;
    }

    fn finish(builder: *Builder, footer: events.Footer) ReadError!Summary {
        var threads: std.ArrayList(ThreadRow) = .empty;
        var mixed: u64 = 0;
        for (builder.threads.values(), builder.threads.keys()) |*thread, id| {
            builder.finishPairs(thread, footer.cut_line != null);
            if (thread.complete.items.len > 0) {
                mixed += @intFromBool(thread.has_pairs);
                try builder.nestComplete(thread);
            }
            if (thread.busy_ns > 0) {
                try threads.append(builder.arena, .{ .thread_id = id.thread_id, .busy_ns = thread.busy_ns });
            }
        }
        std.mem.sort(ThreadRow, threads.items, {}, isBusier);

        return .{
            .rows = try builder.finishRows(),
            .paths = try builder.finishPaths(),
            .paths_cut = builder.paths.cut_count,
            .counters = try builder.finishCounters(),
            .threads = threads.items,
            .thread_count = builder.threads.count(),
            .elapsed_ns = if (builder.last_ns < builder.first_ns) 0 else @intCast(builder.last_ns - builder.first_ns),
            .footer = footer,
            .skipped = builder.skipped,
            .closed_at_cut = builder.closed_at_cut,
            .mixed_threads = mixed,
        };
    }

    fn finishPaths(builder: *Builder) Allocator.Error![]const Path {
        const found = try builder.paths.list(builder.arena);
        const named = try builder.arena.alloc(Path, found.len);
        for (named, found) |*path, item| {
            const key = builder.rows.keys()[item.row];
            path.* = .{
                .name = key.name,
                .file = key.file,
                .line = key.line,
                .depth = item.depth,
                .total_ns = item.total_ns,
                .self_ns = item.self_ns,
                .recursive = item.recursive,
            };
        }

        return named;
    }

    fn finishCounters(builder: *Builder) Allocator.Error![]const Counter {
        const found = builder.counters.map.values();
        // With no span, the times are from the first sample.
        var base_ns = builder.first_ns;
        if (builder.last_ns < builder.first_ns) {
            for (found) |totals| base_ns = @min(base_ns, totals.first.time_ns);
        }
        const list = try builder.arena.alloc(Counter, found.len);
        for (list, builder.counters.map.keys(), found) |*counter, key, totals| {
            counter.* = .{
                .name = key.name,
                .series = key.series,
                .process_id = key.process_id,
                .sample_count = totals.sample_count,
                .start = totals.first.value,
                .lowest = totals.lowest,
                .peak = totals.peak.value,
                .end = totals.last.value,
                .peak_at_ns = totals.peak.time_ns -| base_ns,
                .peak_thread = totals.peak.thread_id,
                .peak_spans = try builder.spanNames(totals.peak.path),
            };
        }
        std.mem.sort(Counter, list, {}, isCounterBefore);

        return list;
    }

    /// The names of the spans of `path`, the outermost first.
    fn spanNames(builder: *const Builder, path: u32) Allocator.Error![]const []const u8 {
        const nodes = builder.paths.nodes.keys();
        var names: std.ArrayList([]const u8) = .empty;
        var next = path;
        // A parent is made before its child, so the index goes down each turn.
        while (next != paths_module.none) : (next = nodes[next].parent) {
            try names.append(builder.arena, builder.rows.keys()[nodes[next].row].name);
        }
        std.mem.reverse([]const u8, names.items);

        return names.items;
    }

    fn finishRows(builder: *Builder) Allocator.Error![]Row {
        var rows: std.ArrayList(Row) = .empty;
        for (builder.rows.values()) |found| {
            // A span that never ended has no times.
            if (found.count == 0) continue;
            var row = found;
            row.longest_at_ns = @intCast(@as(i64, @bitCast(row.longest_at_ns)) - builder.first_ns);
            try rows.append(builder.arena, row);
        }
        std.mem.sort(Row, rows.items, Order.self, isRowBefore);

        return rows.items;
    }
};

/// The path of the innermost span of `row` in `open`, a stack of `Open` or
/// `Span`. Null when there is none.
fn pathOfRow(open: anytype, row: u32) ?u32 {
    var index = open.len;
    // A recursive span is usually near, so the search is short.
    while (index > 0) {
        index -= 1;
        if (open[index].row == row) return open[index].path;
    }

    return null;
}

fn isCounterBefore(_: void, a: Counter, b: Counter) bool {
    const names = std.mem.order(u8, a.name, b.name);
    if (names != .eq) return names == .lt;
    const series = std.mem.order(u8, a.series, b.series);
    if (series != .eq) return series == .lt;

    return a.process_id < b.process_id;
}

fn endOf(start_ns: i64, length_ns: u64) i64 {
    return start_ns +| @as(i64, @intCast(length_ns));
}

/// The order of complete events: by start, and the longer one first, because it
/// is around the other.
fn isOutside(_: void, a: Complete, b: Complete) bool {
    if (a.start_ns != b.start_ns) return a.start_ns < b.start_ns;

    return a.length_ns > b.length_ns;
}

fn isBusier(_: void, a: ThreadRow, b: ThreadRow) bool {
    if (a.busy_ns != b.busy_ns) return a.busy_ns > b.busy_ns;

    return a.thread_id < b.thread_id;
}

/// The column that sorts the rows.
pub const Order = enum { self, total, count, mean, longest };

/// The order of the rows: `order`, then self and total time, all largest first.
/// The name and location make the order of equal values stable.
pub fn isRowBefore(order: Order, a: Row, b: Row) bool {
    const values: [2]u64 = switch (order) {
        .self => .{ a.self_ns, b.self_ns },
        .total => .{ a.total_ns, b.total_ns },
        .count => .{ a.count, b.count },
        .mean => .{ a.meanNs(), b.meanNs() },
        .longest => .{ a.longest_ns, b.longest_ns },
    };
    if (values[0] != values[1]) return values[0] > values[1];
    if (a.self_ns != b.self_ns) return a.self_ns > b.self_ns;
    if (a.total_ns != b.total_ns) return a.total_ns > b.total_ns;
    const names = std.mem.order(u8, a.name, b.name);
    if (names != .eq) return names == .lt;
    const files = std.mem.order(u8, a.file orelse "", b.file orelse "");
    if (files != .eq) return files == .lt;

    return a.line < b.line;
}
