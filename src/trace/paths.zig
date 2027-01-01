//! The chains of spans of a trace: each span with the spans around it. Equal
//! chains of all threads are one path. A span inside a span of the same row joins
//! the path of the outer one, so that recursion is one line.

const std = @import("std");
const Allocator = std.mem.Allocator;

/// The most different paths. A deeper span then counts for the path around it.
pub const paths_max = 256 * 1024;
/// The parent of a path with no span around it.
pub const none = std.math.maxInt(u32);

/// One span that ended, as its path sees it.
pub const Time = struct {
    length_ns: u64,
    /// The length without the child spans.
    self_ns: u64,
    /// A span of the same row is around this one.
    nested: bool,
};

/// One path, in the order of a tree: each path comes after its parent, and before
/// the next path that is not inside it.
pub const Path = struct {
    /// The row of the innermost span.
    row: u32,
    /// The number of paths around this one.
    depth: u32,
    /// The time of the spans of this path, with their child spans.
    total_ns: u64,
    /// The time of the spans without their child spans.
    self_ns: u64,
    /// The path holds spans inside spans of the same row.
    recursive: bool,
};

const Key = struct { parent: u32, row: u32 };

const Node = struct {
    total_ns: u64 = 0,
    self_ns: u64 = 0,
    recursive: bool = false,
};

/// Gets the spans and adds up each path.
pub const Paths = struct {
    nodes: std.AutoArrayHashMapUnmanaged(Key, Node) = .empty,
    /// Spans with no path of their own, because there are `paths_max` paths.
    cut_count: u64 = 0,

    /// The path of a span of `row` inside the span of `parent`.
    pub fn child(
        paths: *Paths,
        arena: Allocator,
        /// The path around the span, or `none`.
        parent: u32,
        row: u32,
    ) Allocator.Error!u32 {
        const key: Key = .{ .parent = parent, .row = row };
        if (paths.nodes.getIndex(key)) |index| return @intCast(index);
        if (paths.nodes.count() == paths_max) {
            paths.cut_count += 1;
            return parent;
        }
        try paths.nodes.put(arena, key, .{});

        return @intCast(paths.nodes.count() - 1);
    }

    /// Adds one span to its path.
    pub fn record(paths: *Paths, path: u32, time: Time) void {
        if (path == none) return;
        const node = &paths.nodes.values()[path];
        node.self_ns +|= time.self_ns;
        if (time.nested) node.recursive = true else node.total_ns +|= time.length_ns;
    }

    /// The paths as a tree, the largest total first at each level.
    pub fn list(paths: *Paths, arena: Allocator) Allocator.Error![]const Path {
        const keys = paths.nodes.keys();
        const nodes = paths.nodes.values();
        try fillTotals(arena, keys, nodes);
        const order = try arena.alloc(u32, keys.len);
        for (order, 0..) |*item, index| item.* = @intCast(index);
        std.mem.sort(u32, order, nodes, isSmaller);
        // A list of children for each path. The smallest goes in first, so the
        // largest is at the head.
        const first = try arena.alloc(u32, keys.len);
        const next = try arena.alloc(u32, keys.len);
        @memset(first, none);
        var root: u32 = none;
        for (order) |index| {
            const parent = keys[index].parent;
            const head = if (parent == none) &root else &first[parent];
            next[index] = head.*;
            head.* = index;
        }

        return walk(arena, paths, root, first, next);
    }
};

/// A span with no end has no time of its own. Its path then has the time of the
/// paths inside it.
fn fillTotals(arena: Allocator, keys: []const Key, nodes: []Node) Allocator.Error!void {
    const inside = try arena.alloc(u64, nodes.len);
    @memset(inside, 0);
    var index = nodes.len;
    // A path is made after its parent, so this order does the children first.
    while (index > 0) {
        index -= 1;
        nodes[index].total_ns = @max(nodes[index].total_ns, inside[index]);
        const parent = keys[index].parent;
        if (parent != none) inside[parent] +|= nodes[index].total_ns;
    }
}

fn isSmaller(nodes: []const Node, a: u32, b: u32) bool {
    if (nodes[a].total_ns != nodes[b].total_ns) return nodes[a].total_ns < nodes[b].total_ns;

    return a > b;
}

/// Puts the tree in one list, with no recursion.
fn walk(
    arena: Allocator,
    paths: *const Paths,
    root: u32,
    first: []const u32,
    next: []const u32,
) Allocator.Error![]const Path {
    const Visit = struct { path: u32, depth: u32 };
    var found: std.ArrayList(Path) = .empty;
    var pending: std.ArrayList(Visit) = .empty;
    if (root != none) try pending.append(arena, .{ .path = root, .depth = 0 });
    // Each turn takes one path, and each path goes in one time.
    while (pending.pop()) |visit| {
        const node = paths.nodes.values()[visit.path];
        try found.append(arena, .{
            .row = paths.nodes.keys()[visit.path].row,
            .depth = visit.depth,
            .total_ns = node.total_ns,
            .self_ns = node.self_ns,
            .recursive = node.recursive,
        });
        // The child is on top of the next path, so it comes first.
        if (next[visit.path] != none) try pending.append(arena, .{ .path = next[visit.path], .depth = visit.depth });
        if (first[visit.path] != none) {
            try pending.append(arena, .{ .path = first[visit.path], .depth = visit.depth + 1 });
        }
    }

    return found.items;
}
