const std = @import("std");
const stdx = @import("stdx");
const testing = std.testing;
const air = @import("../air.zig");
const formats = @import("../formats.zig");
const report = @import("../report.zig");

fn function(name: []const u8, line: u32) air.Node {
    return .{ .name = name, .source = .{ .module = "", .file = "src/a.zig", .line = line }, .kind = .function };
}

fn edge(from: u32, to: u32, kind: air.EdgeKind) air.Edge {
    return .{ .from = @fromBackingInt(from), .to = @fromBackingInt(to), .kind = kind };
}

/// `main` calls `a.run`, which calls itself and has the address of `b.run`.
const program: air.Program = .{
    .nodes = &.{ function("root/main", 1), function("root/a.run", 5), function("root/@\"b\".run", 9) },
    .edges = &.{ edge(0, 1, .call), edge(1, 1, .call), edge(1, 2, .reference) },
};

const Answer = struct {
    failed_steps: []const []const u8,
    functions: []const struct { name: []const u8, path: ?[]const u8, line: ?u32, kind: air.NodeKind },
    edges: []const struct { from: u32, to: u32, kind: air.EdgeKind },
    groups: ?[]const []const u32 = null,
    calls_through_a_value: ?usize = null,
};

fn answer(arena: std.mem.Allocator, query: report.Query, format: formats.Format) ![]const u8 {
    var output: std.Io.Writer.Allocating = .init(arena);
    const terminal: std.Io.Terminal = .{ .writer = &output.writer, .mode = .no_color };
    _ = try formats.write(arena, terminal, program, query, .{}, format);

    return output.written();
}

fn parsed(arena: std.mem.Allocator, query: report.Query) !Answer {
    const text = try answer(arena, query, .json);

    return stdx.json.parse(Answer, arena, text, .{ .dialect = .json });
}

test "write gives JSON with positions in its own list" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const callers = try parsed(arena.allocator(), .{ .callers = "@\"b\".run" });

    try testing.expectEqual(2, callers.functions.len);
    try testing.expectEqualStrings("a.run", callers.functions[1].name);
    // The edge keeps its direction: from the caller.
    try testing.expectEqual(1, callers.edges[0].from);
    try testing.expectEqual(0, callers.edges[0].to);
    try testing.expectEqual(null, callers.groups);

    const cycles = try parsed(arena.allocator(), .cycles);
    try testing.expectEqual(1, cycles.functions.len);
    try testing.expectEqualSlices(u32, &.{0}, cycles.groups.?[0]);

    const summary = try parsed(arena.allocator(), .summary);
    try testing.expectEqual(3, summary.edges.len);
    try testing.expectEqual(0, summary.calls_through_a_value);
}

test "write gives DOT with quoted labels" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const text = try answer(arena.allocator(), .{ .callees = "a.run" }, .dot);

    try testing.expectEqualStrings(
        \\digraph callgraph {
        \\  rankdir=LR;
        \\  node [shape=box];
        \\  n0 [label="a.run\nsrc/a.zig:5"];
        \\  n1 [label="@\"b\".run\nsrc/a.zig:9"];
        \\  n0 -> n0;
        \\  n0 -> n1 [style=dotted];
        \\}
        \\
    , text);
}
