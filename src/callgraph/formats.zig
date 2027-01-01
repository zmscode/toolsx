//! The answers of `toolsx callgraph` as JSON and as DOT, for other programs. It
//! takes the graph that `graph.view` gives, and reads no file.
//!
//! `stdx.json` only reads JSON, so `std.json` writes it here.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const air = @import("air.zig");
const graph_file = @import("graph.zig");
const report = @import("report.zig");
const unused = @import("unused.zig");

const Graph = graph_file.Graph;
const NodeIndex = air.NodeIndex;

pub const Format = enum { text, json, dot };

/// The functions and edges that answer a question. An edge has positions in
/// `nodes`, not in the graph.
const Part = struct {
    nodes: []const NodeIndex,
    edges: []const air.Edge,
    /// The recursive groups, as positions in `nodes`. Only for a question about them.
    groups: ?[]const []const usize = null,
};

const Selection = struct {
    arena: Allocator,
    /// The node of the graph, then its position in the answer.
    positions: std.AutoArrayHashMapUnmanaged(NodeIndex, void) = .empty,
    edges: std.ArrayList(air.Edge) = .empty,

    fn add(selection: *Selection, node: NodeIndex) Allocator.Error!NodeIndex {
        const entry = try selection.positions.getOrPut(selection.arena, node);

        return @fromBackingInt(@intCast(entry.index));
    }

    fn join(selection: *Selection, from: NodeIndex, to: NodeIndex, kind: air.EdgeKind) Allocator.Error!void {
        const edge: air.Edge = .{ .from = try selection.add(from), .to = try selection.add(to), .kind = kind };
        try selection.edges.append(selection.arena, edge);
    }

    fn part(selection: Selection) Part {
        return .{ .nodes = selection.positions.keys(), .edges = selection.edges.items };
    }
};

/// Writes the answer to `query`. Returns the exit code, as `report.write` does.
pub fn write(
    /// An arena, because the function frees nothing.
    arena: Allocator,
    /// Where the answer goes, and why there is none.
    terminal: Io.Terminal,
    program: air.Program,
    query: report.Query,
    options: report.Options,
    /// `.json` or `.dot`.
    format: Format,
) report.WriteError!u8 {
    const asked: report.Report = try .init(arena, terminal, program, options);
    var selection: Selection = .{ .arena = arena };
    var code: u8 = 0;
    const part: Part = switch (query) {
        .summary => try whole(asked),
        .cycles => try cycles(asked, &selection),
        .callers => |name| try near(asked, &selection, name, .to) orelse return 1,
        .callees => |name| try near(asked, &selection, name, .from) orelse return 1,
        .path => |ends| found: {
            const from = try report.findOne(asked, ends.from) orelse return 1;
            const to = try report.findOne(asked, ends.to) orelse return 1;
            code = try chain(asked, &selection, from, to);

            break :found selection.part();
        },
    };
    switch (format) {
        .text => unreachable,
        .json => try writeJson(arena, terminal.writer, program, part, query == .summary, options.failed_steps),
        .dot => try writeDot(terminal.writer, program, part, options.failed_steps),
    }

    return code;
}

/// Writes the unused functions as JSON.
pub fn writeUnused(
    writer: *Io.Writer,
    result: unused.Result,
    /// The `zig build` steps that were read.
    steps: []const []const u8,
    /// Those of them that failed.
    failed_steps: []const []const u8,
) Io.Writer.Error!void {
    const value = .{
        .unused = result.unused,
        .not_compiled = result.not_compiled,
        .steps = steps,
        .failed_steps = failed_steps,
    };
    try std.json.Stringify.value(value, .{}, writer);
    try writer.writeByte('\n');
}

fn whole(asked: report.Report) Allocator.Error!Part {
    const nodes = try asked.arena.alloc(NodeIndex, asked.program.nodes.len);
    for (nodes, 0..) |*node, index| node.* = @fromBackingInt(@intCast(index));

    return .{ .nodes = nodes, .edges = asked.program.edges, .groups = try groupsOf(asked, null) };
}

/// The groups that the report shows, as positions. A null `selection` means that
/// a position is the node itself.
fn groupsOf(asked: report.Report, selection: ?*Selection) Allocator.Error![]const []const usize {
    const found = try report.groupsOf(asked);
    const groups = try asked.arena.alloc([]const usize, found.shown.len);
    for (groups, found.shown) |*group, members| {
        const positions = try asked.arena.alloc(usize, members.len);
        for (positions, members) |*position, node| {
            const at = if (selection) |into| try into.add(node) else node;
            position.* = @backingInt(at);
        }
        group.* = positions;
    }

    return groups;
}

/// Each recursive group, with the calls inside it.
fn cycles(asked: report.Report, selection: *Selection) Allocator.Error!Part {
    const groups = try groupsOf(asked, selection);
    const found = try report.groupsOf(asked);
    for (found.shown) |members| {
        for (members) |node| {
            for (asked.graph.linksOf(node)) |link| {
                if (!graph_file.calls.contains(link.kind) or std.mem.findScalar(NodeIndex, members, link.node) == null) continue;
                try selection.join(node, link.node, link.kind);
            }
        }
    }
    var part = selection.part();
    part.groups = groups;

    return part;
}

/// The end of each edge that the asked function is at.
const End = enum { from, to };

/// The callers or the callees of `name`, to the asked depth. Null when the name is
/// not one function.
fn near(
    asked: report.Report,
    selection: *Selection,
    name: []const u8,
    end: End,
) report.WriteError!?Part {
    const root = try report.findOne(asked, name) orelse return null;
    const graph: Graph = switch (end) {
        .from => asked.graph,
        .to => try report.reversed(asked),
    };
    _ = try selection.add(root);
    var level_start: usize = 0;
    for (0..asked.options.depth) |_| {
        const level_end = selection.positions.count();
        if (level_start == level_end) break;
        for (level_start..level_end) |position| {
            const node = selection.positions.keys()[position];
            for (graph.linksOf(node)) |link| {
                switch (end) {
                    .from => try selection.join(node, link.node, link.kind),
                    .to => try selection.join(link.node, node, link.kind),
                }
            }
        }
        level_start = level_end;
    }

    return selection.part();
}

/// Adds the shortest chain. Returns 1 when there is none.
fn chain(asked: report.Report, selection: *Selection, from: NodeIndex, to: NodeIndex) Allocator.Error!u8 {
    const found = try report.shortest(asked, from, to) orelse return 1;
    _ = try selection.add(found[0]);
    for (found[0 .. found.len - 1], found[1..]) |before, node| {
        for (asked.graph.linksOf(before)) |link| {
            if (link.node != node) continue;
            try selection.join(before, node, link.kind);
            break;
        }
    }

    return 0;
}

const Function = struct {
    name: []const u8,
    path: ?[]const u8,
    line: ?u32,
    /// A `value` is a constant with functions in it, such as a table.
    kind: air.NodeKind,
};

fn writeJson(
    arena: Allocator,
    writer: *Io.Writer,
    program: air.Program,
    part: Part,
    is_summary: bool,
    failed_steps: []const []const u8,
) report.WriteError!void {
    const functions = try arena.alloc(Function, part.nodes.len);
    for (functions, part.nodes) |*function, index| {
        const node = program.nodes[@backingInt(index)];
        const source = node.source;
        function.* = .{
            .name = report.shortName(node),
            .path = if (source) |found| found.file else null,
            .line = if (source) |found| found.line else null,
            .kind = node.kind,
        };
    }
    var indirect_count: usize = 0;
    for (program.nodes) |node| indirect_count += node.indirect_call_count;

    var json: std.json.Stringify = .{ .writer = writer };
    try json.beginObject();
    try json.objectField("failed_steps");
    try json.write(failed_steps);
    try json.objectField("functions");
    try json.write(functions);
    try json.objectField("edges");
    try json.beginArray();
    for (part.edges) |edge| {
        try json.write(.{ .from = @backingInt(edge.from), .to = @backingInt(edge.to), .kind = edge.kind });
    }
    try json.endArray();
    if (part.groups) |groups| {
        try json.objectField("groups");
        try json.write(groups);
    }
    if (is_summary) {
        try json.objectField("calls_through_a_value");
        try json.write(indirect_count);
    }
    try json.endObject();
    try writer.writeByte('\n');
}

fn writeDot(
    writer: *Io.Writer,
    program: air.Program,
    part: Part,
    failed_steps: []const []const u8,
) Io.Writer.Error!void {
    for (failed_steps) |step| try writer.print("// incomplete: `zig build {s}` failed\n", .{step});
    try writer.writeAll("digraph callgraph {\n  rankdir=LR;\n  node [shape=box];\n");
    for (part.nodes, 0..) |index, position| {
        const node = program.nodes[@backingInt(index)];
        try writer.print("  n{d} [label=\"", .{position});
        try writeLabel(writer, report.shortName(node));
        if (node.source) |source| {
            try writer.writeAll("\\n");
            try writeLabel(writer, source.file);
            try writer.print(":{d}", .{source.line});
        }
        const shape = switch (node.kind) {
            .function => "",
            .value => " shape=ellipse",
        };
        try writer.print("\"{s}];\n", .{shape});
    }
    for (part.edges) |edge| {
        const look = switch (edge.kind) {
            .call => "",
            .inline_call => " [style=dashed]",
            .reference => " [style=dotted]",
            .may_call => " [arrowhead=empty]",
        };
        try writer.print("  n{d} -> n{d}{s};\n", .{ @backingInt(edge.from), @backingInt(edge.to), look });
    }
    try writer.writeAll("}\n");
}

/// Text inside a quoted DOT label.
fn writeLabel(writer: *Io.Writer, text: []const u8) Io.Writer.Error!void {
    for (text) |byte| {
        if (byte == '"' or byte == '\\') try writer.writeByte('\\');
        try writer.writeByte(byte);
    }
}

test {
    _ = @import("tests/formats_test.zig");
}
