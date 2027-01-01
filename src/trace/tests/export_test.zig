//! Tests of the JSON and ZON output of `toolsx trace`.

const std = @import("std");
const Io = std.Io;
const testing = std.testing;
const data = @import("../export.zig");
const stats = @import("../stats.zig");

const source =
    \\{"traceEvents":[
    \\{"ph":"B","name":"a \"b\"","ts":0,"pid":1,"tid":5,"args":{"file":"m.zig","line":3}},
    \\{"ph":"E","name":"a \"b\"","ts":2,"pid":1,"tid":5},
    \\{"ph":"C","name":"bytes","ts":1,"pid":1,"tid":5,"args":{"value":8}}
    \\],"otherData":{"dropped_events":4}}
;

/// The parts of the output that the tests read back.
const Read = struct {
    elapsed_ns: u64,
    spans: []const struct { name: []const u8, file: ?[]const u8, line: u32, self_ns: u64, mean_ns: u64 },
    counters: []const struct { name: []const u8, peak: f64 },
    problems: struct { cut_line: ?u64, dropped_events: u64 },
};

fn writeSource(arena: std.mem.Allocator, format: @import("../config.zig").Format) ![:0]const u8 {
    var reader: Io.Reader = .fixed(source);
    const summary = try stats.read(arena, &reader, .fast);
    var out: Io.Writer.Allocating = .init(arena);
    try data.write(arena, &out.writer, format, summary);

    return arena.dupeSentinel(u8, out.written(), 0);
}

fn expectRead(found: Read) !void {
    try testing.expectEqual(2000, found.elapsed_ns);
    try testing.expectEqualStrings("a \"b\"", found.spans[0].name);
    try testing.expectEqualStrings("m.zig", found.spans[0].file.?);
    try testing.expectEqual(3, found.spans[0].line);
    try testing.expectEqual(2000, found.spans[0].self_ns);
    try testing.expectEqual(2000, found.spans[0].mean_ns);
    try testing.expectEqualStrings("bytes", found.counters[0].name);
    try testing.expectEqual(8, found.counters[0].peak);
    try testing.expectEqual(null, found.problems.cut_line);
    try testing.expectEqual(4, found.problems.dropped_events);
}

test "the JSON output can be read back" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const text = try writeSource(arena.allocator(), .json);
    const found = try std.json.parseFromSliceLeaky(Read, arena.allocator(), text, .{ .ignore_unknown_fields = true });

    try expectRead(found);
}

test "the ZON output can be read back" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const text = try writeSource(arena.allocator(), .zon);
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const found = try std.zon.parse.fromSlice(Read, .{
        .gpa = testing.allocator,
        .arena = arena.allocator(),
        .source = text,
        .diagnostics = &diagnostics,
        .ignore_unknown_fields = true,
    });

    try expectRead(found);
}
