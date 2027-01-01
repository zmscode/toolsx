//! Tests of `toolsx trace`: the totals, damaged files and the text.

const std = @import("std");
const Io = std.Io;
const testing = std.testing;
const events = @import("../events.zig");
const report = @import("../report.zig");
const stats = @import("../stats.zig");
const trace = @import("../trace.zig");

fn read(arena: std.mem.Allocator, text: []const u8) stats.ReadError!stats.Summary {
    var reader: Io.Reader = .fixed(text);

    return stats.read(arena, &reader, .fast);
}

/// A trace file with `items`, which are the items of the array.
fn readEvents(arena: std.mem.Allocator, comptime items: []const u8) !stats.Summary {
    return read(arena, "{\"traceEvents\":[" ++ items ++ "]}");
}

inline fn event(comptime phase: []const u8, comptime name: []const u8, comptime ts: []const u8, comptime tid: []const u8) []const u8 {
    return "{\"ph\":\"" ++ phase ++ "\",\"name\":\"" ++ name ++ "\",\"ts\":" ++ ts ++
        ",\"pid\":1,\"tid\":" ++ tid ++ "}";
}

fn expectRow(row: stats.Row, name: []const u8, count: u64, total_ns: u64, self_ns: u64, longest_ns: u64) !void {
    try testing.expectEqualStrings(name, row.name);
    try testing.expectEqual(count, row.count);
    try testing.expectEqual(total_ns, row.total_ns);
    try testing.expectEqual(self_ns, row.self_ns);
    try testing.expectEqual(longest_ns, row.longest_ns);
}

test "self time leaves out the child spans, at each level" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const summary = try readEvents(arena.allocator(), event("B", "outer", "0.000", "1") ++ "," ++
        event("B", "middle", "1.000", "1") ++ "," ++ event("B", "inner", "2.000", "1") ++ "," ++
        event("E", "inner", "5.500", "1") ++ "," ++ event("E", "middle", "7.000", "1") ++ "," ++
        event("B", "middle", "7.000", "1") ++ "," ++ event("E", "middle", "9.000", "1") ++ "," ++
        event("E", "outer", "10.000", "1"));

    try testing.expectEqual(3, summary.rows.len);
    try expectRow(summary.rows[0], "middle", 2, 8000, 4500, 6000);
    try expectRow(summary.rows[1], "inner", 1, 3500, 3500, 3500);
    try expectRow(summary.rows[2], "outer", 1, 10000, 2000, 10000);
    try testing.expectEqual(stats.Skipped{}, summary.skipped);
}

test "a span inside itself adds nothing to the total of its row" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const summary = try readEvents(arena.allocator(), event("B", "walk", "0", "1") ++ "," ++
        event("B", "walk", "2", "1") ++ "," ++ event("E", "walk", "6", "1") ++ "," ++ event("E", "walk", "10", "1"));

    try expectRow(summary.rows[0], "walk", 2, 10000, 10000, 10000);
    try testing.expectEqual(7000, summary.rows[0].meanNs());
}

test "each thread has its own spans" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    // The events of the two threads mix, and are not in time order together.
    const summary = try readEvents(arena.allocator(), event("B", "work", "5", "1") ++ "," ++
        event("B", "work", "0", "2") ++ "," ++ event("E", "work", "8", "1") ++ "," ++
        event("E", "work", "20", "2") ++ "," ++ event("i", "mark", "1", "3"));

    try testing.expectEqual(3, summary.thread_count);
    try testing.expectEqual(1, summary.rows.len);
    try expectRow(summary.rows[0], "work", 2, 23000, 23000, 20000);
}

test "the same name at a different location has its own row" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const summary = try read(arena.allocator(),
        \\{"otherData":{"dropped_events":3,"overwritten_events":4},"traceEvents":[
        \\{"ph":"B","name":"load","ts":0,"pid":1,"tid":1,"args":{"file":"a.zig","line":3}},
        \\{"ph":"E","name":"load","ts":4,"pid":1,"tid":1},
        \\{"ph":"B","name":"load","ts":4,"pid":1,"tid":1,"args":{"file":"a.zig","line":9}},
        \\{"ph":"E","name":"load","ts":6,"pid":1,"tid":1},
        \\{"ph":"B","name":"load","ts":6,"pid":1,"tid":1,"args":{"line":3,"file":"a.zig","more":[{}]}},
        \\{"ph":"E","name":"load","ts":7,"pid":1,"tid":1},
        \\{"ph":"C","name":"files","ts":7,"pid":1,"tid":1,"args":{"value":42}}
        \\]}
    );

    try testing.expectEqual(2, summary.rows.len);
    try testing.expectEqual(3, summary.rows[0].line);
    try testing.expectEqualStrings("a.zig", summary.rows[0].file.?);
    try expectRow(summary.rows[0], "load", 2, 5000, 5000, 4000);
    try testing.expectEqual(9, summary.rows[1].line);
    try testing.expectEqual(3, summary.footer.dropped_events);
    try testing.expectEqual(4, summary.footer.overwritten_events);
}

test "a damaged event is skipped and counted" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const damaged =
        \\7,[],
        \\{"name":"no phase","ts":1,"tid":1},
        \\{"ph":"B","ts":1,"tid":1},
        \\{"ph":"B","name":4,"ts":1,"tid":1},
        \\{"ph":"B","name":"n","ts":"1","tid":1},
        \\{"ph":"B","name":"n","ts":1e99,"tid":1},
        \\{"ph":"B","name":"n","ts":1},
        \\{"ph":"B","name":"n","ts":1,"tid":1.5},
        \\{"ph":"b","name":"n","ts":1,"tid":1},
        \\{"ph":"M","name":"thread_name","tid":1},
        \\
    ;
    const summary = try readEvents(arena.allocator(), damaged ++ event("B", "good", "1", "1") ++ "," ++
        event("E", "good", "2", "1"));

    try testing.expectEqual(9, summary.skipped.invalid);
    try testing.expectEqual(1, summary.skipped.other_phase);
    try testing.expectEqual(1, summary.rows.len);
    try expectRow(summary.rows[0], "good", 1, 1000, 1000, 1000);
}

test "starts and ends with no partner are skipped" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    // `lost` has no end. Its child `child` stays a child of `outer`.
    const summary = try readEvents(arena.allocator(), event("E", "early", "0", "1") ++ "," ++
        event("B", "outer", "1", "1") ++ "," ++ event("B", "lost", "2", "1") ++ "," ++
        event("B", "child", "3", "1") ++ "," ++ event("E", "child", "5", "1") ++ "," ++
        event("E", "other", "6", "1") ++ "," ++ event("E", "outer", "9", "1") ++ "," ++
        event("B", "open", "10", "1"));

    try testing.expectEqual(4, summary.skipped.unmatched);
    try testing.expectEqual(2, summary.rows.len);
    try expectRow(summary.rows[0], "outer", 1, 8000, 6000, 8000);
    try expectRow(summary.rows[1], "child", 1, 2000, 2000, 2000);
}

test "an end with no name ends the innermost span" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const summary = try readEvents(arena.allocator(), event("B", "a", "0", "1") ++
        \\,{"ph":"E","ts":2,"tid":1,"pid":1}
    );

    try expectRow(summary.rows[0], "a", 1, 2000, 2000, 2000);
}

test "an event with an earlier time is skipped, so no self time is negative" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const summary = try readEvents(arena.allocator(), event("B", "a", "10", "1") ++ "," ++
        event("B", "b", "5", "1") ++ "," ++ event("E", "a", "12", "1"));

    try testing.expectEqual(1, summary.skipped.out_of_order);
    try expectRow(summary.rows[0], "a", 1, 2000, 2000, 2000);
}

test "spans deeper than the limit are skipped, and their ends too" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var text: Io.Writer.Allocating = .init(arena.allocator());
    const writer = &text.writer;
    try writer.writeAll("{\"traceEvents\":[");
    for (0..stats.depth_max + 2) |_| try writer.writeAll(event("B", "deep", "0", "1") ++ ",");
    for (0..stats.depth_max + 2) |_| try writer.writeAll(event("E", "deep", "1", "1") ++ ",");
    try writer.writeAll("{\"ph\":\"M\"}]}");
    const summary = try read(arena.allocator(), text.written());

    try testing.expectEqual(2, summary.skipped.too_deep);
    try testing.expectEqual(0, summary.skipped.unmatched);
    try testing.expectEqual(stats.depth_max, summary.rows[0].count);
}

test "text that ends a list too early is an error, and not a crash" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    for ([_][]const u8{ "[1,}", "[}", "{\"traceEvents\":[1,}", "{\"a\":}", "{\"traceEvents\":[{\"ph\":}" }) |text| {
        try testing.expectError(error.InvalidJson, read(arena.allocator(), text));
    }
}

/// Checks the chains of `summary`, in the order of the tree.
fn expectPaths(summary: stats.Summary, expected: []const struct { []const u8, u32, u64, u64 }) !void {
    try testing.expectEqual(expected.len, summary.paths.len);
    for (expected, summary.paths) |want, path| {
        try testing.expectEqualStrings(want[0], path.name);
        try testing.expectEqual(want[1], path.depth);
        try testing.expectEqual(want[2], path.total_ns);
        try testing.expectEqual(want[3], path.self_ns);
    }
}

test "paths keep the same span apart under each parent, on all threads" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const summary = try readEvents(arena.allocator(), event("B", "load", "0", "1") ++ "," ++
        event("B", "parse", "1", "1") ++ "," ++ event("E", "parse", "3", "1") ++ "," ++
        event("E", "load", "4", "1") ++ "," ++ event("B", "save", "4", "1") ++ "," ++
        event("B", "parse", "5", "1") ++ "," ++ event("E", "parse", "11", "1") ++ "," ++
        event("E", "save", "12", "1") ++ "," ++ event("B", "load", "0", "2") ++ "," ++
        event("E", "load", "1", "2"));

    try expectPaths(summary, &.{
        .{ "save", 0, 8000, 2000 },
        .{ "parse", 1, 6000, 6000 },
        .{ "load", 0, 5000, 3000 },
        .{ "parse", 1, 2000, 2000 },
    });
}

test "recursion is one path, through other spans too" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const summary = try readEvents(arena.allocator(), event("B", "walk", "0", "1") ++ "," ++
        event("B", "visit", "1", "1") ++ "," ++ event("B", "walk", "2", "1") ++ "," ++
        event("B", "visit", "3", "1") ++ "," ++ event("E", "visit", "5", "1") ++ "," ++
        event("E", "walk", "6", "1") ++ "," ++ event("E", "visit", "8", "1") ++ "," ++
        event("E", "walk", "10", "1"));

    try expectPaths(summary, &.{ .{ "walk", 0, 10000, 5000 }, .{ "visit", 1, 7000, 5000 } });
    try testing.expect(summary.paths[0].recursive);
}

test "a path with no end has the time of the paths inside it" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const summary = try readEvents(arena.allocator(), event("B", "open", "0", "1") ++ "," ++
        event("B", "child", "1", "1") ++ "," ++ event("E", "child", "3", "1"));

    try expectPaths(summary, &.{ .{ "open", 0, 2000, 0 }, .{ "child", 1, 2000, 2000 } });
}

test "complete events have paths too" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const summary = try read(arena.allocator(),
        \\[{"ph":"X","name":"inner","ts":2,"dur":3,"tid":1},
        \\{"ph":"X","name":"outer","ts":0,"dur":10,"tid":1}]
    );

    try expectPaths(summary, &.{ .{ "outer", 0, 10000, 7000 }, .{ "inner", 1, 3000, 3000 } });
}

test "the report shows the paths as a tree, without the small ones" {
    var buffer: [4096]u8 = undefined;
    var writer: Io.Writer = .fixed(&buffer);
    var rows = [_]stats.Row{.{ .name = "a", .file = null, .line = 0, .count = 1, .self_ns = 1000 }};
    try report.write(.{ .writer = &writer, .mode = .no_color }, .{
        .rows = &rows,
        .thread_count = 1,
        .paths = &.{
            .{ .name = "a", .file = "m.zig", .line = 3, .depth = 0, .total_ns = 1000, .self_ns = 400 },
            .{ .name = "b", .file = null, .line = 0, .depth = 1, .total_ns = 600, .self_ns = 595 },
            .{ .name = "c", .file = null, .line = 0, .depth = 2, .total_ns = 5, .self_ns = 5 },
        },
    }, .{});

    const text = writer.buffered();
    try testing.expect(std.mem.find(u8, text,
        \\total%  self%      total  path
        \\100.0%  40.0%    1.0 µs  a  m.zig:3
        \\ 60.0%  59.5%    600 ns  └─ b
        \\1 paths are hidden. Show more with --hide-below=0 --top=0
    ) != null);
}

/// A counter event with `args`.
inline fn counterEvent(comptime name: []const u8, comptime ts: []const u8, comptime tid: []const u8, comptime args: []const u8) []const u8 {
    return "{\"ph\":\"C\",\"name\":\"" ++ name ++ "\",\"ts\":" ++ ts ++
        ",\"pid\":1,\"tid\":" ++ tid ++ ",\"args\":" ++ args ++ "}";
}

test "a counter takes its start and end by time, from all threads" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    // The file holds the events of one thread and then those of the next.
    const summary = try readEvents(arena.allocator(), event("B", "load", "0", "1") ++ "," ++
        counterEvent("heap", "2", "1", "{\"value\":900}") ++ "," ++
        counterEvent("heap", "6", "1", "{\"value\":5}") ++ "," ++
        event("E", "load", "9", "1") ++ "," ++
        counterEvent("heap", "1", "2", "{\"value\":100}") ++ "," ++
        counterEvent("heap", "4", "2", "{\"value\":900}"));

    try testing.expectEqual(1, summary.counters.len);
    const counter = summary.counters[0];
    try testing.expectEqualStrings("heap", counter.name);
    try testing.expectEqualStrings("", counter.series);
    try testing.expectEqual(4, counter.sample_count);
    try testing.expectEqual(100, counter.start);
    try testing.expectEqual(5, counter.lowest);
    try testing.expectEqual(900, counter.peak);
    try testing.expectEqual(5, counter.end);
    // The first of the two equal peaks.
    try testing.expectEqual(2000, counter.peak_at_ns);
    try testing.expectEqual(1, counter.peak_thread);
    try testing.expectEqual(1, counter.peak_spans.len);
    try testing.expectEqualStrings("load", counter.peak_spans[0]);
}

test "a peak tells the spans around it, the outermost first" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const summary = try readEvents(arena.allocator(), event("B", "outer", "0", "1") ++ "," ++
        event("B", "inner", "1", "1") ++ "," ++ counterEvent("n", "2", "1", "{\"value\":1}") ++ "," ++
        event("E", "inner", "3", "1") ++ "," ++ event("E", "outer", "4", "1"));

    const spans = summary.counters[0].peak_spans;
    try testing.expectEqual(2, spans.len);
    try testing.expectEqualStrings("outer", spans[0]);
    try testing.expectEqualStrings("inner", spans[1]);
}

test "each key of args is a counter, and a counter with no number is skipped" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const summary = try readEvents(arena.allocator(), counterEvent("io", "1", "1", "{\"write\":-2.5,\"read\":7}") ++ "," ++
        counterEvent("io", "2", "1", "{\"read\":\"many\"}") ++ "," ++ counterEvent("io", "3", "1", "{}"));

    try testing.expectEqual(2, summary.skipped.invalid);
    try testing.expectEqual(2, summary.counters.len);
    try testing.expectEqualStrings("read", summary.counters[0].series);
    try testing.expectEqual(7, summary.counters[0].peak);
    try testing.expectEqualStrings("write", summary.counters[1].series);
    try testing.expectEqual(-2.5, summary.counters[1].peak);
    // With no span, the times are from the first sample.
    try testing.expectEqual(0, summary.counters[0].peak_at_ns);
}

test "the report shows the counters, also of a trace with no span" {
    var buffer: [2048]u8 = undefined;
    var writer: Io.Writer = .fixed(&buffer);
    try report.write(.{ .writer = &writer, .mode = .no_color }, .{
        .rows = &.{},
        .thread_count = 1,
        .counters = &.{.{
            .name = "heap\x1b[2J",
            .sample_count = 3,
            .start = 10,
            .lowest = 0,
            .peak = 4096,
            .end = 0,
            .peak_at_ns = 1500,
            .peak_thread = 4,
            .peak_spans = &.{ "load", "parse" },
        }},
    }, .{});

    const text = writer.buffered();
    try testing.expect(std.mem.find(u8, text,
        \\          10            0         4096            0         3  heap?[2J
        \\    peak at +1.5 µs, thread 4, in load › parse
    ) != null);
}

test "a file that is not a trace is an error" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const memory = arena.allocator();

    for ([_][]const u8{ "", "{", "nonsense", "{\"traceEvents\":[", "{\"traceEvents\":[{]}" }) |text| {
        try testing.expectError(error.InvalidJson, read(memory, text));
    }
    for ([_][]const u8{
        "7",
        "{}",
        "{\"traceEvents\":{}}",
        "{\"traceEvents\":[],\"otherData\":{\"dropped_events\":-1}}",
    }) |text| {
        try testing.expectError(error.NotATrace, read(memory, text));
    }
    const long = try memory.alloc(u8, events.string_bytes_max + 1);
    @memset(long, 'a');
    const text = try std.fmt.allocPrint(memory, "{{\"traceEvents\":[{{\"name\":\"{s}\"}}]}}", .{long});
    try testing.expectError(error.ValueTooLong, read(memory, text));
}

/// A file with the lines that `stdx.trace` writes. `a` is open around `b`.
const written =
    \\{"traceEvents":[
    \\{"ph":"B","name":"a","ts":1.000,"pid":1,"tid":5,"args":{"file":"m.zig","line":3}},
    \\{"ph":"B","name":"b","ts":2.000,"pid":1,"tid":5},
    \\{"ph":"i","name":"say \"hi\"","ts":2.500,"pid":1,"tid":5,"s":"t"},
    \\{"ph":"C","name":"n","ts":2.600,"pid":1,"tid":5,"args":{"value":9}},
    \\{"ph":"E","name":"b","ts":4.000,"pid":1,"tid":5},
    \\{"ph":"E","name":"a","ts":9.000,"pid":1,"tid":5}
    \\],"otherData":{"dropped_events":2,"overwritten_events":0}}
    \\
;

test "the line reader and the JSON reader give the same result" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const fast = try read(arena.allocator(), written);
    var reader: Io.Reader = .fixed(written);
    const whole = try stats.read(arena.allocator(), &reader, .json_only);

    for ([_]stats.Summary{ fast, whole }) |summary| {
        try testing.expectEqual(null, summary.footer.cut_line);
        try testing.expectEqual(2, summary.footer.dropped_events);
        try testing.expectEqual(stats.Skipped{}, summary.skipped);
        try expectRow(summary.rows[0], "a", 1, 8000, 6000, 8000);
        try expectRow(summary.rows[1], "b", 1, 2000, 2000, 2000);
        try testing.expectEqual(9, summary.counters[0].peak);
        try testing.expectEqual(1600, summary.counters[0].peak_at_ns);
        try testing.expectEqual(8000, summary.elapsed_ns);
        try testing.expectEqual(1000, summary.rows[1].longest_at_ns);
        try testing.expectEqual(8000, summary.threads[0].busy_ns);
    }
}

test "a cut file gives the spans before the cut, and ends the open ones" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const cut = std.mem.find(u8, written, "{\"ph\":\"E\",\"name\":\"a\"").? + 12;
    const summary = try read(arena.allocator(), written[0..cut]);

    try testing.expectEqual(7, summary.footer.cut_line.?);
    try testing.expectEqual(1, summary.closed_at_cut);
    try expectRow(summary.rows[0], "b", 1, 2000, 2000, 2000);
    try expectRow(summary.rows[1], "a", 1, 3000, 1000, 3000);
}

test "a damaged line of stdx.trace loses only its event" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const damaged = try std.mem.replaceOwned(u8, arena.allocator(), written, "\"ts\":2.500", "\"ts\":2.\x00@0");
    const summary = try read(arena.allocator(), damaged);

    try testing.expectEqual(null, summary.footer.cut_line);
    try testing.expectEqual(1, summary.skipped.invalid);
    try testing.expectEqual(2, summary.rows.len);
}

test "two events with no comma between them are not correct JSON" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const joined = try std.mem.replaceOwned(u8, arena.allocator(), written, "\"tid\":5},\n{\"ph\":\"i\"", "\"tid\":5}\n{\"ph\":\"i\"");
    const summary = try read(arena.allocator(), joined);

    try testing.expectEqual(4, summary.footer.cut_line.?);
}

test "complete events nest by their times, in any order" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    // A bare array, with no object around it.
    const summary = try read(arena.allocator(),
        \\[{"ph":"X","name":"inner","ts":2,"dur":3,"tid":1},
        \\{"ph":"X","name":"outer","ts":0,"dur":10,"tid":1},
        \\{"ph":"X","name":"late","ts":9,"dur":5,"tid":1},
        \\{"ph":"X","name":"next","ts":10,"dur":1,"tid":1}]
    );

    try testing.expectEqual(1, summary.skipped.overlapping);
    try testing.expectEqual(3, summary.rows.len);
    try expectRow(summary.rows[0], "outer", 1, 10000, 7000, 10000);
    try expectRow(summary.rows[1], "inner", 1, 3000, 3000, 3000);
    try expectRow(summary.rows[2], "next", 1, 1000, 1000, 1000);
}

test "a trace with no events has no rows" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const summary = try readEvents(arena.allocator(), "");

    try testing.expectEqual(0, summary.rows.len);
    try testing.expectEqual(0, summary.thread_count);
}

test "the report shows shares, times and locations, and no control characters" {
    var buffer: [2048]u8 = undefined;
    var writer: Io.Writer = .fixed(&buffer);
    var rows = [_]stats.Row{ .{
        .name = "load\x1b[2J",
        .file = "a.zig",
        .line = 7,
        .count = 2,
        .total_ns = 3000,
        .length_sum_ns = 3000,
        .self_ns = 3000,
        .longest_ns = 2000,
        .longest_at_ns = 500,
        .longest_thread = 4,
    }, .{ .name = "save", .file = null, .line = 0, .count = 1, .self_ns = 1000 } };
    try report.write(.{ .writer = &writer, .mode = .no_color }, .{
        .rows = &rows,
        .thread_count = 1,
        .elapsed_ns = 4000,
    }, .{ .top = 1, .width = 72 });

    try testing.expectEqualStrings(
        \\╭─ toolsx trace ───────────────────────────────────────────────────────╮
        \\│ 4.0 µs elapsed   threads: 1   spans: 3                               │
        \\╰──────────────────────────────────────────────────────────────────────╯
        \\
        \\─ spans ────────────────────────────────────────────────────────────────
        \\ self%                    self     total     count      mean       max  span
        \\ 75.0%  █████████···    3.0 µs    3.0 µs         2    1.5 µs    2.0 µs  load?[2J  a.zig:7
        \\1 more rows. Show all with --top=0
        \\
        \\─ longest spans of the top rows, to find in a viewer ───────────────────
        \\load?[2J    2.0 µs  at +500 ns, thread 4
        \\save          0 ns  at +0 ns, thread 0
        \\
        \\Times are elapsed time, not CPU time. Self time includes the time that a span waits.
        \\
    , writer.buffered());
}

test "the report replaces C1 controls and bytes that are not UTF-8" {
    var buffer: [2048]u8 = undefined;
    var writer: Io.Writer = .fixed(&buffer);
    var rows = [_]stats.Row{.{ .name = "load\u{9b}2J", .file = "a\xff.zig", .line = 7, .count = 1 }};
    try report.write(.{ .writer = &writer, .mode = .no_color }, .{
        .rows = &rows,
        .thread_count = 1,
    }, .{ .width = 72 });

    try testing.expect(std.mem.find(u8, writer.buffered(), "load?2J  a?.zig:7") != null);
}

test "a warning tells that lost events make the totals low" {
    var buffer: [512]u8 = undefined;
    var writer: Io.Writer = .fixed(&buffer);
    try trace.writeWarnings(.{ .writer = &writer, .mode = .no_color }, .{
        .rows = &.{},
        .thread_count = 0,
        .footer = .{ .dropped_events = 5, .overwritten_events = 6 },
    });

    try testing.expectEqualStrings(
        \\warning: 5 events were dropped, so the totals are low
        \\warning: 6 events were overwritten, so the totals are low
        \\
    , writer.buffered());
}

test "fuzz the reader" {
    try testing.fuzz({}, fuzzRead, .{ .corpus = &.{written} });
}

/// The line reader must not accept text that the JSON reader does not.
fn fuzzRead(_: void, smith: *testing.Smith) !void {
    var buffer: [512]u8 = undefined;
    const text = buffer[0..smith.slice(&buffer)];
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const summary = read(arena.allocator(), text) catch return;
    for (summary.rows) |row| try testing.expect(row.self_ns <= row.length_sum_ns);
    var reader: Io.Reader = .fixed(text);
    const whole = stats.read(arena.allocator(), &reader, .json_only) catch return;
    if (summary.footer.cut_line != null or whole.footer.cut_line != null) return;
    try testing.expectEqual(whole.rows.len, summary.rows.len);
    for (whole.rows, summary.rows) |expected, found| try testing.expectEqual(expected.self_ns, found.self_ns);
}

test "two events on one line are both read" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const joined = try std.mem.replaceOwned(u8, arena.allocator(), written, "\"tid\":5},\n{\"ph\":\"B\"", "\"tid\":5},{\"ph\":\"B\"");
    const other = try std.mem.replaceOwned(u8, arena.allocator(), joined, "\"line\":3}},\n", "\"line\":3}},");
    const summary = try read(arena.allocator(), other);

    try testing.expectEqual(stats.Skipped{}, summary.skipped);
    try testing.expectEqual(2, summary.rows.len);
}
