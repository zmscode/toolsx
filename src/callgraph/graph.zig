//! Questions about the graph that `air.zig` reads: what leads to what, what is
//! recursive, and how one function reaches another. It also joins the graphs of
//! several programs.
//!
//! It computes only. No function here calls itself.

const std = @import("std");
const Allocator = std.mem.Allocator;
const air = @import("air.zig");

const NodeIndex = air.NodeIndex;
const EdgeKind = air.EdgeKind;

/// The edges that a query follows.
pub const Kinds = std.EnumSet(EdgeKind);
/// The edges that run a function.
pub const calls: Kinds = .initMany(&.{ .call, .inline_call });
/// The calls, with those through a value that can reach the target.
pub const may_calls: Kinds = .initMany(&.{ .call, .inline_call, .may_call });
/// Each use that is certain: a call, or the address of a function.
const certain_uses: Kinds = .initMany(&.{ .call, .inline_call, .reference });
/// Each edge. A function whose address is used can run.
pub const uses: Kinds = .full;

/// One edge, from the node that has it.
pub const Link = struct {
    node: NodeIndex,
    kind: EdgeKind,
};

/// A program with its edges in order of their first node.
pub const Graph = struct {
    nodes: []const air.Node,
    /// The edges of node `n` are `links[starts[n]..starts[n + 1]]`.
    starts: []const u32,
    links: []const Link,

    /// Indexes the edges of `program`. The graph points into `program`.
    pub fn init(arena: Allocator, program: air.Program) Allocator.Error!Graph {
        const starts = try arena.alloc(u32, program.nodes.len + 1);
        @memset(starts, 0);
        for (program.edges) |edge| starts[@backingInt(edge.from) + 1] += 1;
        for (1..starts.len) |index| starts[index] += starts[index - 1];

        const links = try arena.alloc(Link, program.edges.len);
        const filled = try arena.dupe(u32, starts);
        for (program.edges) |edge| {
            const from = @backingInt(edge.from);
            links[filled[from]] = .{ .node = edge.to, .kind = edge.kind };
            filled[from] += 1;
        }

        return .{ .nodes = program.nodes, .starts = starts, .links = links };
    }

    /// The edges of one node.
    pub fn linksOf(graph: Graph, node: NodeIndex) []const Link {
        const index = @backingInt(node);

        return graph.links[graph.starts[index]..graph.starts[index + 1]];
    }

    /// The functions that no other node uses: `main` of the start code, tests,
    /// `export` functions and others that only the compiler uses.
    pub fn entries(graph: Graph, arena: Allocator) Allocator.Error![]const NodeIndex {
        var used: std.bit_set.Dynamic = try .initEmpty(arena, graph.nodes.len);
        for (0..graph.nodes.len) |from| {
            for (graph.linksOf(at(from))) |link| {
                if (@backingInt(link.node) != from) used.set(@backingInt(link.node));
            }
        }

        var result: std.ArrayList(NodeIndex) = .empty;
        for (graph.nodes, 0..) |node, index| {
            if (node.kind == .function and !used.isSet(index)) try result.append(arena, at(index));
        }

        return result.items;
    }

    /// The nodes that `roots` lead to, with the roots. A set bit is a node index.
    pub fn reachable(
        graph: Graph,
        arena: Allocator,
        roots: []const NodeIndex,
        kinds: Kinds,
    ) Allocator.Error!std.bit_set.Dynamic {
        var seen: std.bit_set.Dynamic = try .initEmpty(arena, graph.nodes.len);
        var waiting: std.ArrayList(NodeIndex) = .empty;
        for (roots) |root| {
            seen.set(@backingInt(root));
            try waiting.append(arena, root);
        }
        // Each node goes in `waiting` one time, but for a root that is given twice.
        while (waiting.pop()) |node| {
            for (graph.linksOf(node)) |link| {
                if (!kinds.contains(link.kind) or seen.isSet(@backingInt(link.node))) continue;
                seen.set(@backingInt(link.node));
                try waiting.append(arena, link.node);
            }
        }

        return seen;
    }

    /// The shortest chain of one edge or more from `from` to `to`, with both
    /// ends. With `from` equal to `to`, it is the shortest way back. Null when
    /// there is no chain.
    pub fn path(
        graph: Graph,
        arena: Allocator,
        from: NodeIndex,
        to: NodeIndex,
        kinds: Kinds,
    ) Allocator.Error!?[]const NodeIndex {
        // The node before each node in its shortest chain.
        const before = try arena.alloc(?NodeIndex, graph.nodes.len);
        @memset(before, null);
        var queue: std.ArrayList(NodeIndex) = .empty;
        try queue.append(arena, from);
        var head: usize = 0;
        while (head < queue.items.len) : (head += 1) {
            const node = queue.items[head];
            for (graph.linksOf(node)) |link| {
                if (!kinds.contains(link.kind) or before[@backingInt(link.node)] != null) continue;
                before[@backingInt(link.node)] = node;
                if (link.node == to) return try chain(arena, before, from, to);
                try queue.append(arena, link.node);
            }
        }

        return null;
    }

    /// Each group of nodes that can call each other, and each node that calls
    /// itself. The nodes of a group, and the groups, are in order of their index.
    /// A call through a value is not known, so it is not found.
    pub fn cycles(graph: Graph, arena: Allocator) Allocator.Error![]const []const NodeIndex {
        var search: Search = try .init(arena, graph);
        for (0..graph.nodes.len) |index| {
            if (search.order[index] == null) try search.visit(at(index));
        }
        std.mem.sort([]const NodeIndex, search.groups.items, {}, isEarlierGroup);

        return search.groups.items;
    }
};

fn at(index: usize) NodeIndex {
    return @fromBackingInt(@intCast(index));
}

fn chain(
    arena: Allocator,
    before: []const ?NodeIndex,
    from: NodeIndex,
    to: NodeIndex,
) Allocator.Error![]const NodeIndex {
    var result: std.ArrayList(NodeIndex) = .empty;
    try result.append(arena, to);
    var node = before[@backingInt(to)].?;
    // The chain has each node one time at most, so it ends.
    while (node != from) : (node = before[@backingInt(node)].?) try result.append(arena, node);
    try result.append(arena, from);
    std.mem.reverse(NodeIndex, result.items);

    return result.items;
}

fn isEarlierGroup(_: void, a: []const NodeIndex, b: []const NodeIndex) bool {
    return @backingInt(a[0]) < @backingInt(b[0]);
}

fn isEarlier(_: void, a: NodeIndex, b: NodeIndex) bool {
    return @backingInt(a) < @backingInt(b);
}

/// Tarjan's search for strongly connected groups, with its own stack in place of
/// recursion.
const Search = struct {
    arena: Allocator,
    graph: Graph,
    /// When the search found each node. Null before that.
    order: []?u32,
    /// The earliest node that each node leads back to.
    low: []u32,
    open: std.bit_set.Dynamic,
    /// The nodes that have no group yet.
    stack: std.ArrayList(NodeIndex) = .empty,
    /// The nodes that the search is in, each with its next edge.
    frames: std.ArrayList(struct { node: NodeIndex, next: usize }) = .empty,
    groups: std.ArrayList([]const NodeIndex) = .empty,
    count: u32 = 0,

    fn init(arena: Allocator, graph: Graph) Allocator.Error!Search {
        const order = try arena.alloc(?u32, graph.nodes.len);
        @memset(order, null);

        return .{
            .arena = arena,
            .graph = graph,
            .order = order,
            .low = try arena.alloc(u32, graph.nodes.len),
            .open = try .initEmpty(arena, graph.nodes.len),
        };
    }

    fn enter(search: *Search, node: NodeIndex) Allocator.Error!void {
        const index = @backingInt(node);
        search.order[index] = search.count;
        search.low[index] = search.count;
        search.count += 1;
        search.open.set(index);
        try search.stack.append(search.arena, node);
        try search.frames.append(search.arena, .{ .node = node, .next = 0 });
    }

    /// Finds each group that `root` leads to.
    fn visit(search: *Search, root: NodeIndex) Allocator.Error!void {
        try search.enter(root);
        // Each edge is read one time, so this ends.
        while (search.frames.items.len > 0) {
            const frame = &search.frames.items[search.frames.items.len - 1];
            const links = search.graph.linksOf(frame.node);
            if (frame.next == links.len) {
                try search.leave();
                continue;
            }
            const link = links[frame.next];
            frame.next += 1;
            if (!calls.contains(link.kind)) continue;

            const target = @backingInt(link.node);
            if (search.order[target]) |found| {
                if (search.open.isSet(target)) search.lower(frame.node, found);
            } else try search.enter(link.node);
        }
    }

    fn lower(search: *Search, node: NodeIndex, low: u32) void {
        const index = @backingInt(node);
        search.low[index] = @min(search.low[index], low);
    }

    /// Leaves a node whose edges are all read. Takes its group off the stack when
    /// it is the first node of the group.
    fn leave(search: *Search) Allocator.Error!void {
        const node = search.frames.pop().?.node;
        const index = @backingInt(node);
        if (search.frames.getLastOrNull()) |parent| search.lower(parent.node, search.low[index]);
        if (search.low[index] != search.order[index].?) return;

        const first = std.mem.findScalarLast(NodeIndex, search.stack.items, node).?;
        const members = search.stack.items[first..];
        for (members) |member| search.open.unset(@backingInt(member));
        if (members.len > 1 or search.callsItself(node)) {
            const group = try search.arena.dupe(NodeIndex, members);
            std.mem.sort(NodeIndex, group, {}, isEarlier);
            try search.groups.append(search.arena, group);
        }
        search.stack.shrinkRetainingCapacity(first);
    }

    fn callsItself(search: Search, node: NodeIndex) bool {
        for (search.graph.linksOf(node)) |link| {
            if (link.node == node and calls.contains(link.kind)) return true;
        }

        return false;
    }
};

/// Joins the graphs of several programs. A declaration is one node when its
/// source is the same, or its name when it has no source. Each instance of a
/// generic function stays a node of its own.
///
/// The caller gives each module a name that is the same in each program, and that
/// no other module has.
pub fn join(arena: Allocator, programs: []const air.Program) Allocator.Error!air.Program {
    var joiner: Joiner = .{ .arena = arena };
    // A node with a source comes first, so that a bare name can find it.
    for (programs) |program| {
        for (program.nodes) |node| {
            if (node.source != null) _ = try joiner.add(node);
        }
    }
    for (programs) |program| {
        const joined = try arena.alloc(NodeIndex, program.nodes.len);
        for (joined, program.nodes) |*index, node| {
            index.* = try joiner.add(node);
        }
        for (program.edges) |edge| {
            const from = joined[@backingInt(edge.from)];
            const to = joined[@backingInt(edge.to)];
            try joiner.edges.put(arena, .{ .from = from, .to = to, .kind = edge.kind }, {});
        }
    }

    return .{ .nodes = joiner.nodes.items, .edges = joiner.edges.keys() };
}

const Joiner = struct {
    arena: Allocator,
    nodes: std.ArrayList(air.Node) = .empty,
    edges: std.array_hash_map.Auto(air.Edge, void) = .empty,
    sources: std.StringHashMapUnmanaged(NodeIndex) = .empty,
    names: std.StringHashMapUnmanaged(NodeIndex) = .empty,

    /// The joined node of `node`, which is new when no program had it.
    fn add(joiner: *Joiner, node: air.Node) Allocator.Error!NodeIndex {
        const source = node.source orelse {
            const entry = try joiner.names.getOrPut(joiner.arena, node.name);
            if (!entry.found_existing) entry.value_ptr.* = try joiner.append(node);
            joiner.raise(entry.value_ptr.*, node);

            return entry.value_ptr.*;
        };
        if (node.is_instance) return joiner.append(node);
        const key = try std.fmt.allocPrint(joiner.arena, "{s}:{s}:{d}:{t}:{s}", .{
            source.module, source.file, source.line, node.kind, node.name,
        });
        const entry = try joiner.sources.getOrPut(joiner.arena, key);
        if (!entry.found_existing) entry.value_ptr.* = try joiner.append(node);
        joiner.raise(entry.value_ptr.*, node);
        _ = try joiner.names.getOrPutValue(joiner.arena, node.name, entry.value_ptr.*);

        return entry.value_ptr.*;
    }

    fn append(joiner: *Joiner, node: air.Node) Allocator.Error!NodeIndex {
        const index = at(joiner.nodes.items.len);
        try joiner.nodes.append(joiner.arena, node);

        return index;
    }

    fn connect(joiner: *Joiner, from: NodeIndex, to: NodeIndex, kind: EdgeKind) Allocator.Error!void {
        // A value can hold its own address.
        if (from == to and kind == .reference) return;
        try joiner.edges.put(joiner.arena, .{ .from = from, .to = to, .kind = kind }, {});
    }

    /// Programs can differ, so a node keeps its largest count.
    fn raise(joiner: *Joiner, index: NodeIndex, node: air.Node) void {
        const joined = &joiner.nodes.items[@backingInt(index)];
        joined.indirect_call_count = @max(joined.indirect_call_count, node.indirect_call_count);
    }
};

/// The graph of the shown nodes only, with one node for each declaration: the
/// instances of a generic function are one again.
///
/// A chain through hidden nodes is one edge. It is a `call` when each step
/// calls, and a `reference` when not.
pub fn view(
    /// An arena, because the function frees nothing.
    arena: Allocator,
    program: air.Program,
    /// True at the index of each node that the result has.
    shown: []const bool,
) Allocator.Error!air.Program {
    const indexed: Graph = try .init(arena, program);
    var result: Joiner = .{ .arena = arena };
    const joined = try arena.alloc(NodeIndex, program.nodes.len);
    var sources: std.StringHashMapUnmanaged(NodeIndex) = .empty;
    for (program.nodes, shown, joined) |node, is_shown, *index| {
        if (!is_shown) continue;
        const key = if (node.source) |source|
            try std.fmt.allocPrint(arena, "{s}:{s}:{d}:{t}", .{ source.module, source.file, source.line, node.kind })
        else
            node.name;
        const entry = try sources.getOrPut(arena, key);
        if (!entry.found_existing) {
            entry.value_ptr.* = try result.append(node);
        } else {
            const merged = &result.nodes.items[@backingInt(entry.value_ptr.*)];
            merged.indirect_call_count += node.indirect_call_count;
            if (isBetterName(node.name, merged.name)) merged.name = node.name;
        }
        index.* = entry.value_ptr.*;
    }

    var walk: Walk = .{ .arena = arena, .graph = indexed, .shown = shown };
    for (shown, 0..) |is_shown, from| {
        if (!is_shown) continue;
        // Calls first, so that a node that is also referenced counts as called.
        const called = try walk.reach(at(from), calls);
        const possible = try walk.reach(at(from), may_calls);
        // Not through a value: after an address, that would name all that std can call.
        const used = try walk.reach(at(from), certain_uses);
        for (called) |link| try result.connect(joined[from], joined[@backingInt(link.node)], link.kind);
        for (possible) |link| {
            if (link.kind != .may_call or containsNode(called, link.node)) continue;
            try result.connect(joined[from], joined[@backingInt(link.node)], .may_call);
        }
        for (used) |link| {
            if (containsNode(called, link.node) or containsNode(possible, link.node)) continue;
            try result.connect(joined[from], joined[@backingInt(link.node)], .reference);
        }
    }

    return sorted(arena, .{ .nodes = result.nodes.items, .edges = result.edges.keys() });
}

/// A file can be in more than one module, and each program then has its own
/// name for a function. The one that is shown must not depend on which program
/// comes first, so it is the shortest.
fn isBetterName(name: []const u8, than: []const u8) bool {
    const left = std.mem.cutPrefix(u8, name, "root/") orelse name;
    const right = std.mem.cutPrefix(u8, than, "root/") orelse than;
    if (left.len != right.len) return left.len < right.len;

    return std.mem.order(u8, left, right) == .lt;
}

/// The same graph with its nodes in the order of their places, so that two runs
/// give the same text.
fn sorted(arena: Allocator, program: air.Program) Allocator.Error!air.Program {
    const order = try arena.alloc(u32, program.nodes.len);
    for (order, 0..) |*old, index| old.* = @intCast(index);
    std.mem.sort(u32, order, program.nodes, isNodeBefore);

    const nodes = try arena.alloc(air.Node, program.nodes.len);
    const moved = try arena.alloc(NodeIndex, program.nodes.len);
    for (order, nodes, 0..) |old, *node, new| {
        node.* = program.nodes[old];
        moved[old] = @fromBackingInt(@intCast(new));
    }
    const edges = try arena.alloc(air.Edge, program.edges.len);
    for (edges, program.edges) |*edge, before| {
        edge.* = .{ .from = moved[@backingInt(before.from)], .to = moved[@backingInt(before.to)], .kind = before.kind };
    }
    std.mem.sort(air.Edge, edges, {}, isEdgeBefore);

    return .{ .nodes = nodes, .edges = edges };
}

/// By file, line and name. A node with no place comes last.
fn isNodeBefore(nodes: []const air.Node, left: u32, right: u32) bool {
    const a = nodes[left];
    const b = nodes[right];
    const source_a = a.source orelse return b.source == null and std.mem.order(u8, a.name, b.name) == .lt;
    const source_b = b.source orelse return true;
    const by_file = std.mem.order(u8, source_a.file, source_b.file);
    if (by_file != .eq) return by_file == .lt;
    if (source_a.line != source_b.line) return source_a.line < source_b.line;

    return std.mem.order(u8, a.name, b.name) == .lt;
}

fn isEdgeBefore(_: void, a: air.Edge, b: air.Edge) bool {
    if (a.from != b.from) return @backingInt(a.from) < @backingInt(b.from);
    if (a.to != b.to) return @backingInt(a.to) < @backingInt(b.to);

    return @backingInt(a.kind) < @backingInt(b.kind);
}

fn containsNode(links: []const Link, node: NodeIndex) bool {
    for (links) |link| {
        if (link.node == node) return true;
    }

    return false;
}

/// Finds the shown nodes that a node leads to through hidden ones.
const Walk = struct {
    arena: Allocator,
    graph: Graph,
    shown: []const bool,

    /// Each shown node once. The kind is that of the first step, but a chain with
    /// a call through a value is only a call that can happen.
    fn reach(walk: *Walk, from: NodeIndex, kinds: Kinds) Allocator.Error![]const Link {
        var found: std.ArrayList(Link) = .empty;
        var seen: std.AutoHashMapUnmanaged(NodeIndex, void) = .empty;
        var waiting: std.ArrayList(Link) = .empty;
        for (walk.graph.linksOf(from)) |link| {
            if (kinds.contains(link.kind)) try waiting.append(walk.arena, link);
        }
        var head: usize = 0;
        while (head < waiting.items.len) : (head += 1) {
            const step = waiting.items[head];
            if ((try seen.getOrPut(walk.arena, step.node)).found_existing) continue;
            if (walk.shown[@backingInt(step.node)]) {
                try found.append(walk.arena, step);
                continue;
            }
            for (walk.graph.linksOf(step.node)) |link| {
                if (!kinds.contains(link.kind)) continue;
                // An `inline` step that goes on is a call.
                const first: EdgeKind = if (step.kind == .inline_call) .call else step.kind;
                const through_value = link.kind == .may_call and first != .reference;
                const kind: EdgeKind = if (through_value) .may_call else first;
                try waiting.append(walk.arena, .{ .node = link.node, .kind = kind });
            }
        }

        return found.items;
    }
};

test {
    _ = @import("tests/graph_test.zig");
}
