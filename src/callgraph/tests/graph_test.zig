const std = @import("std");
const testing = std.testing;
const air = @import("../air.zig");
const graph_file = @import("../graph.zig");

const Graph = graph_file.Graph;
const NodeIndex = air.NodeIndex;

fn at(index: u32) NodeIndex {
    return @fromBackingInt(index);
}

fn edge(from: u32, to: u32, kind: air.EdgeKind) air.Edge {
    return .{ .from = at(from), .to = at(to), .kind = kind };
}

/// A function in `a.zig`. Its line is its identity in `join`.
fn function(name: []const u8, line: u32) air.Node {
    return .{ .name = name, .source = .{ .module = "root", .file = "a.zig", .line = line }, .kind = .function };
}

const four = [_]air.Node{ function("a", 1), function("b", 2), function("c", 3), function("d", 4) };

fn build(arena: std.mem.Allocator, edges: []const air.Edge) !Graph {
    return .init(arena, .{ .nodes = &four, .edges = edges });
}

fn expectNodes(expected: []const u32, actual: []const NodeIndex) !void {
    try testing.expectEqual(expected.len, actual.len);
    for (expected, actual) |wanted, node| try testing.expectEqual(at(wanted), node);
}

test "linksOf gives the edges of one node, in any order of the program" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const graph = try build(arena.allocator(), &.{ edge(2, 0, .call), edge(0, 1, .call), edge(2, 3, .reference) });

    try testing.expectEqual(1, graph.linksOf(at(0)).len);
    try testing.expectEqual(0, graph.linksOf(at(1)).len);
    try testing.expectEqual(2, graph.linksOf(at(2)).len);
    try testing.expectEqual(at(3), graph.linksOf(at(2))[1].node);
}

test "entries gives the functions that no other node uses" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    // A function that only calls itself is still an entry.
    const graph = try build(arena.allocator(), &.{ edge(0, 1, .call), edge(2, 2, .call), edge(1, 3, .reference) });

    try expectNodes(&.{ 0, 2 }, try graph.entries(arena.allocator()));
}

test "reachable follows only the kinds that it gets" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const graph = try build(gpa, &.{ edge(0, 1, .inline_call), edge(1, 2, .reference) });

    const run = try graph.reachable(gpa, &.{at(0)}, graph_file.calls);
    try testing.expectEqual(2, run.count());
    try testing.expect(!run.isSet(2));

    const used = try graph.reachable(gpa, &.{at(0)}, graph_file.uses);
    try testing.expectEqual(3, used.count());
    try testing.expect(!used.isSet(3));
}

test "path gives the shortest chain with both ends" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const graph = try build(gpa, &.{ edge(0, 1, .call), edge(1, 2, .call), edge(2, 3, .call), edge(0, 2, .call) });

    try expectNodes(&.{ 0, 2, 3 }, (try graph.path(gpa, at(0), at(3), graph_file.calls)).?);
    try testing.expectEqual(null, try graph.path(gpa, at(3), at(0), graph_file.calls));
}

test "path from a node to itself is the way back" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const graph = try build(gpa, &.{ edge(0, 1, .call), edge(1, 0, .call), edge(2, 2, .call) });

    try expectNodes(&.{ 0, 1, 0 }, (try graph.path(gpa, at(0), at(0), graph_file.calls)).?);
    try expectNodes(&.{ 2, 2 }, (try graph.path(gpa, at(2), at(2), graph_file.calls)).?);
    try testing.expectEqual(null, try graph.path(gpa, at(3), at(3), graph_file.calls));
}

test "cycles finds each group once, and a function that calls itself" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const graph = try build(arena.allocator(), &.{
        edge(0, 2, .call),
        edge(2, 1, .inline_call),
        edge(1, 0, .call),
        edge(3, 3, .call),
        edge(1, 3, .call),
    });
    const groups = try graph.cycles(arena.allocator());

    try testing.expectEqual(2, groups.len);
    try expectNodes(&.{ 0, 1, 2 }, groups[0]);
    try expectNodes(&.{3}, groups[1]);
}

test "cycles does not count a reference" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const graph = try build(arena.allocator(), &.{ edge(0, 1, .call), edge(1, 0, .reference), edge(2, 2, .reference) });

    try testing.expectEqual(0, (try graph.cycles(arena.allocator())).len);
}

test "cycles reads a long chain without a deep stack" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const nodes = try gpa.alloc(air.Node, 100_000);
    @memset(nodes, function("a", 1));
    const edges = try gpa.alloc(air.Edge, nodes.len);
    for (edges, 0..) |*link, index| link.* = edge(@intCast(index), @intCast((index + 1) % nodes.len), .call);
    const graph: Graph = try .init(gpa, .{ .nodes = nodes, .edges = edges });
    const groups = try graph.cycles(gpa);

    try testing.expectEqual(1, groups.len);
    try testing.expectEqual(nodes.len, groups[0].len);
}

test "join makes one node of a declaration that two programs have" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const bare: air.Node = .{ .name = "root/inner", .source = null, .kind = .function };
    var counted = function("b", 2);
    counted.indirect_call_count = 2;
    const joined = try graph_file.join(arena.allocator(), &.{
        .{ .nodes = &.{ function("a", 1), function("b", 2), bare }, .edges = &.{ edge(0, 1, .call), edge(0, 2, .inline_call) } },
        // The other order, and one edge that the first program does not have.
        .{ .nodes = &.{ bare, counted, function("a", 1) }, .edges = &.{ edge(2, 1, .call), edge(1, 0, .inline_call) } },
    });

    try testing.expectEqual(3, joined.nodes.len);
    try testing.expectEqual(3, joined.edges.len);
    try testing.expectEqual(2, joined.nodes[1].indirect_call_count);
}

test "view makes one edge of a chain through hidden nodes, and keeps instances apart" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var first = function("sort", 9);
    first.is_instance = true;
    const second = first;
    // `a` calls `c` through one instance, and `b` calls `d` through the other.
    const program: air.Program = .{
        .nodes = &.{ function("a", 1), function("b", 2), first, second, function("c", 3), function("d", 4) },
        .edges = &.{ edge(0, 2, .call), edge(1, 3, .call), edge(2, 4, .call), edge(3, 5, .reference) },
    };
    const shown = [_]bool{ true, true, false, false, true, true };
    const viewed = try graph_file.view(arena.allocator(), program, &shown);

    try testing.expectEqual(4, viewed.nodes.len);
    try testing.expectEqualSlices(air.Edge, &.{ edge(0, 2, .call), edge(1, 3, .reference) }, viewed.edges);
}

test "view makes one node of the instances that it shows" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var instance = function("twice", 9);
    instance.is_instance = true;
    instance.indirect_call_count = 1;
    const program: air.Program = .{
        .nodes = &.{ function("a", 1), instance, instance },
        .edges = &.{ edge(0, 1, .call), edge(0, 2, .call) },
    };
    const viewed = try graph_file.view(arena.allocator(), program, &.{ true, true, true });

    try testing.expectEqual(2, viewed.nodes.len);
    try testing.expectEqual(1, viewed.edges.len);
    try testing.expectEqual(2, viewed.nodes[1].indirect_call_count);
}

test "view gives the same text for each order of the programs" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    // `b` is in two modules, so each program has its own name for it.
    const first: air.Program = .{
        .nodes = &.{ function("stdx/b", 2), function("root/a", 1) },
        .edges = &.{edge(1, 0, .call)},
    };
    const second: air.Program = .{ .nodes = &.{ function("root/b", 2), function("root/c", 3) }, .edges = &.{} };
    const shown = [_]bool{ true, true, true, true };
    const orders = [_][2]air.Program{ .{ first, second }, .{ second, first } };

    for (orders) |programs| {
        const joined = try graph_file.join(arena.allocator(), &programs);
        const viewed = try graph_file.view(arena.allocator(), joined, shown[0..joined.nodes.len]);

        try testing.expectEqual(3, viewed.nodes.len);
        try testing.expectEqualStrings("root/a", viewed.nodes[0].name);
        try testing.expectEqualStrings("root/b", viewed.nodes[1].name);
        try testing.expectEqualStrings("root/c", viewed.nodes[2].name);
        try testing.expectEqualSlices(air.Edge, &.{edge(0, 1, .call)}, viewed.edges);
    }
}

test "view says that a chain with a call through a value only may call" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    // `a` calls the hidden `b`, which may call `c` through a value.
    const program: air.Program = .{ .nodes = &four, .edges = &.{ edge(0, 1, .call), edge(1, 2, .may_call) } };
    const viewed = try graph_file.view(arena.allocator(), program, &.{ true, false, true, false });

    try testing.expectEqualSlices(air.Edge, &.{edge(0, 1, .may_call)}, viewed.edges);
}

test "view takes no address through a call through a value" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    // `a` has the address of the hidden `b`, which may call `c`.
    const program: air.Program = .{ .nodes = &four, .edges = &.{ edge(0, 1, .reference), edge(1, 2, .may_call) } };
    const viewed = try graph_file.view(arena.allocator(), program, &.{ true, false, true, false });

    try testing.expectEqual(0, viewed.edges.len);
}
