//! The text of the answers of `toolsx callgraph`. It takes the graph that
//! `graph.view` gives, and reads no file.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const style = @import("../style.zig");
const air = @import("air.zig");
const graph_file = @import("graph.zig");
const unused = @import("unused.zig");

const draw = @import("stdx").Io.Terminal.draw;
const Graph = graph_file.Graph;
const NodeIndex = air.NodeIndex;

/// What the user asks.
pub const Query = union(enum) {
    summary,
    callers: []const u8,
    callees: []const u8,
    path: struct { from: []const u8, to: []const u8 },
    cycles,
};

pub const WriteError = Allocator.Error || Io.Terminal.SetColorError;

/// What the user says about the answer.
pub const Options = struct {
    /// How far `callers` and `callees` go.
    depth: u32 = 1,
    /// A recursive group with one of these functions is on purpose, and is not shown.
    allowed_cycles: []const []const u8 = &.{},
    /// Where to say why there is no answer. Null means the terminal of the answer.
    problems: ?Io.Terminal = null,
    /// The `zig build` steps that failed, so the graph can miss functions.
    failed_steps: []const []const u8 = &.{},
};

/// Says that the answer can miss functions and calls, when a step failed.
pub fn writeIncomplete(terminal: Io.Terminal, failed_steps: []const []const u8) Io.Terminal.SetColorError!void {
    if (failed_steps.len == 0) return;
    try style.print(terminal, .failure, "incomplete:", .{});
    for (failed_steps) |step| try terminal.writer.print(" `zig build {s}`", .{step});
    try terminal.writer.writeAll(" failed, so functions and calls can be missing\n");
}

/// What each part of the report needs.
pub const Report = struct {
    arena: Allocator,
    terminal: Io.Terminal,
    program: air.Program,
    graph: Graph,
    options: Options,

    pub fn init(arena: Allocator, terminal: Io.Terminal, program: air.Program, options: Options) Allocator.Error!Report {
        const graph: Graph = try .init(arena, program);

        return .{ .arena = arena, .terminal = terminal, .program = program, .graph = graph, .options = options };
    }
};

/// Writes the answer to `query`. Returns the exit code: 1 when a name is not
/// one function, or when there is no path.
pub fn write(
    /// An arena, because the function frees nothing.
    arena: Allocator,
    terminal: Io.Terminal,
    program: air.Program,
    query: Query,
    options: Options,
) WriteError!u8 {
    const report: Report = try .init(arena, terminal, program, options);
    switch (query) {
        .summary => try writeSummary(report),
        .cycles => {
            try writeCycles(report);
            // A group has only certain calls.
            for (program.edges) |edge| {
                if (edge.kind != .may_call) continue;
                try terminal.writer.writeAll("note: calls through a value are not counted here.\n");
                break;
            }
            try writeUnknown(report);
        },
        .callees => |name| {
            const node = try findOne(report, name) orelse return 1;
            try writeTree(report, report.graph, node, options.depth);
        },
        .callers => |name| {
            const node = try findOne(report, name) orelse return 1;
            try writeTree(report, try reversed(report), node, options.depth);
            try writeUnknown(report);
        },
        .path => |ends| {
            const from = try findOne(report, ends.from) orelse return 1;
            const to = try findOne(report, ends.to) orelse return 1;

            return writePath(report, from, to);
        },
    }

    return 0;
}

/// Writes the functions that no build compiles, and what the builds were.
pub fn writeUnused(
    terminal: Io.Terminal,
    result: unused.Result,
    /// The `zig build` steps that were read.
    steps: []const []const u8,
) Io.Terminal.SetColorError!void {
    const writer = terminal.writer;
    try writeFunctions(terminal, "unused", "no build compiles them, and no code names them", result.unused);
    const named = "code names them: code for a different target, at comptime, or not built";
    try writeFunctions(terminal, "not compiled", named, result.not_compiled);
    try writer.writeAll("checked: a Debug build of");
    for (steps) |step| try writer.print(" `zig build {s}`", .{step});
    try writer.writeAll(". Check each one before you remove it.\n");
}

fn writeFunctions(
    terminal: Io.Terminal,
    heading: []const u8,
    meaning: []const u8,
    functions: []const unused.Function,
) Io.Terminal.SetColorError!void {
    try style.print(terminal, .heading, "{s}:", .{heading});
    try terminal.writer.print(" {d}", .{functions.len});
    if (functions.len > 0) try style.print(terminal, .note, "  {s}", .{meaning});
    try terminal.writer.writeByte('\n');
    for (functions) |function| {
        try terminal.writer.print("  {s}  ", .{function.name});
        try style.print(terminal, .place, "{s}:{d}", .{ function.path, function.line });
        // Other projects can call a `pub` function of a library.
        if (function.is_pub) try style.print(terminal, .note, "  pub", .{});
        try terminal.writer.writeByte('\n');
    }
}

/// The name as the report shows it. The module `root` is the usual one.
pub fn shortName(node: air.Node) []const u8 {
    return std.mem.cutPrefix(u8, node.name, "root/") orelse node.name;
}

/// True when `name` is the end of `short`: its last parts.
fn isEndOf(short: []const u8, name: []const u8) bool {
    return std.mem.endsWith(u8, short, name) and short.len > name.len and short[short.len - name.len - 1] == '.';
}

/// The node that `name` means: its whole name, or its last parts. Writes why not
/// when there is none or more than one.
pub fn findOne(report: Report, name: []const u8) WriteError!?NodeIndex {
    var exact: std.ArrayList(NodeIndex) = .empty;
    var ending: std.ArrayList(NodeIndex) = .empty;
    for (report.program.nodes, 0..) |node, index| {
        const short = shortName(node);
        const node_index: NodeIndex = @fromBackingInt(@intCast(index));
        if (std.mem.eql(u8, short, name) or std.mem.eql(u8, node.name, name)) {
            try exact.append(report.arena, node_index);
        } else if (isEndOf(short, name)) {
            try ending.append(report.arena, node_index);
        }
    }
    const found = if (exact.items.len > 0) exact.items else ending.items;
    if (found.len == 1) return found[0];

    const problems = report.options.problems orelse report.terminal;
    const writer = problems.writer;
    if (found.len == 0) {
        try style.print(problems, .failure, "error:", .{});
        try writer.print(" the graph has no function named {s}\n", .{name});
        try writeNear(report, problems, name);
    } else {
        try style.print(problems, .failure, "error:", .{});
        try writer.print(" {s} can be each of these. Give more of the name:\n", .{name});
        var listing = report;
        listing.terminal = problems;
        for (found) |node| try writeNode(listing, node, 1, "");
    }

    return null;
}

/// The most names that `writeNear` and the summary list.
const listed_max = 5;
/// The longest last part of a name that `isNear` compares.
const near_len_max = 64;

/// Lists the functions whose names are close to one that the graph does not have.
fn writeNear(report: Report, terminal: Io.Terminal, name: []const u8) WriteError!void {
    var listing = report;
    listing.terminal = terminal;
    var count: usize = 0;
    for (report.program.nodes, 0..) |node, index| {
        if (count == listed_max) break;
        if (node.kind != .function or !isNear(lastPart(shortName(node)), lastPart(name))) continue;
        if (count == 0) try terminal.writer.writeAll("Near names:\n");
        try writeNode(listing, @fromBackingInt(@intCast(index)), 1, "");
        count += 1;
    }
}

fn lastPart(name: []const u8) []const u8 {
    const dot = std.mem.findScalarLast(u8, name, '.') orelse return name;

    return name[dot + 1 ..];
}

/// True when one name has the other in it, or a few changed letters make them the
/// same. Case does not count.
fn isNear(a: []const u8, b: []const u8) bool {
    if (a.len == 0 or b.len == 0 or a.len > near_len_max or b.len > near_len_max) return false;
    const short, const long = if (a.len < b.len) .{ a, b } else .{ b, a };
    // A very short name is part of too many others.
    if (short.len >= 3 and std.ascii.findIgnoreCase(long, short) != null) return true;

    return distance(a, b) <= @max(1, short.len / 3);
}

/// The number of letters to add, remove or change to make `a` into `b`.
fn distance(a: []const u8, b: []const u8) usize {
    var row: [near_len_max + 1]usize = undefined;
    for (row[0 .. b.len + 1], 0..) |*cell, index| cell.* = index;
    for (a, 1..) |from, line| {
        var diagonal = row[0];
        row[0] = line;
        for (b, 1..) |to, column| {
            const change = diagonal + @intFromBool(std.ascii.toLower(from) != std.ascii.toLower(to));
            diagonal = row[column];
            row[column] = @min(change, row[column] + 1, row[column - 1] + 1);
        }
    }

    return row[b.len];
}

/// A line for a node: its name, its place and a note.
fn writeNode(report: Report, node: NodeIndex, indent: usize, note: []const u8) WriteError!void {
    const found = report.program.nodes[@backingInt(node)];
    const writer = report.terminal.writer;
    try writer.splatByteAll(' ', indent * 2);
    try writer.writeAll(shortName(found));
    if (found.source) |source| {
        try writer.writeAll("  ");
        try style.print(report.terminal, .place, "{s}:{d}", .{ source.file, source.line });
    }
    if (note.len > 0) try style.print(report.terminal, .note, "  {s}", .{note});
    try writer.writeByte('\n');
}

fn noteOf(kind: air.EdgeKind) []const u8 {
    return switch (kind) {
        .call => "",
        .inline_call => "inline",
        .reference => "reference",
        .may_call => "may call",
    };
}

/// The graph with each edge the other way.
pub fn reversed(report: Report) Allocator.Error!Graph {
    const edges = try report.arena.alloc(air.Edge, report.program.edges.len);
    for (edges, report.program.edges) |*back, edge| back.* = .{ .from = edge.to, .to = edge.from, .kind = edge.kind };

    return .init(report.arena, .{ .nodes = report.program.nodes, .edges = edges });
}

/// A line of a tree that is not written yet.
const Branch = struct {
    node: NodeIndex,
    level: u32,
    note: []const u8,
    /// No branch of the same node comes after this one.
    is_last: bool = true,
};

/// The nodes that `root` leads to in `graph`, as a tree. A node that the tree
/// has already has no branches the second time.
fn writeTree(report: Report, graph: Graph, root: NodeIndex, depth: u32) WriteError!void {
    var waiting: std.ArrayList(Branch) = .empty;
    var seen: std.AutoHashMapUnmanaged(NodeIndex, void) = .empty;
    var guides: draw.Tree = .{};
    try waiting.append(report.arena, .{ .node = root, .level = 0, .note = "" });
    // Each node opens its branches one time, so this ends.
    while (waiting.pop()) |branch| {
        const repeated = (try seen.getOrPut(report.arena, branch.node)).found_existing;
        try guides.guide(report.terminal, branch.level, branch.is_last);
        try writeNode(report, branch.node, 0, branch.note);
        if (repeated or branch.level == depth) continue;

        const links = graph.linksOf(branch.node);
        // The last one goes on the stack first, so that the order stays.
        var index = links.len;
        while (index > 0) : (index -= 1) {
            const link = links[index - 1];
            try waiting.append(report.arena, .{
                .node = link.node,
                .level = branch.level + 1,
                .note = noteOf(link.kind),
                .is_last = index == links.len,
            });
        }
    }
}

/// The shortest chain from `from` to `to`. A chain of calls says more than one
/// that only has the address, so it comes first.
pub fn shortest(report: Report, from: NodeIndex, to: NodeIndex) Allocator.Error!?[]const NodeIndex {
    return try report.graph.path(report.arena, from, to, graph_file.calls) orelse
        try report.graph.path(report.arena, from, to, graph_file.may_calls) orelse
        try report.graph.path(report.arena, from, to, graph_file.uses);
}

/// Says that the answer can miss calls, when a call through a value has no known
/// target.
fn writeUnknown(report: Report) WriteError!void {
    var count: usize = 0;
    for (report.program.nodes) |node| count += node.indirect_call_count;
    if (count == 0) return;
    const form = "note: calls through a value with no known target: {d}. The answer can be incomplete.";
    try style.print(report.terminal, .note, form, .{count});
    try report.terminal.writer.writeByte('\n');
}

/// The recursive groups, without those that are on purpose.
pub const Groups = struct {
    shown: []const []const NodeIndex,
    allowed_count: usize,
};

pub fn groupsOf(report: Report) Allocator.Error!Groups {
    var shown: std.ArrayList([]const NodeIndex) = .empty;
    var allowed_count: usize = 0;
    for (try report.graph.cycles(report.arena)) |group| {
        if (isAllowed(report, group)) {
            allowed_count += 1;
        } else {
            try shown.append(report.arena, group);
        }
    }

    return .{ .shown = shown.items, .allowed_count = allowed_count };
}

fn isAllowed(report: Report, group: []const NodeIndex) bool {
    for (group) |node| {
        const short = shortName(report.program.nodes[@backingInt(node)]);
        for (report.options.allowed_cycles) |name| {
            if (std.mem.eql(u8, short, name) or isEndOf(short, name)) return true;
        }
    }

    return false;
}

fn writePath(report: Report, from: NodeIndex, to: NodeIndex) WriteError!u8 {
    const chain = try shortest(report, from, to) orelse {
        try report.terminal.writer.writeAll("there is no path\n");
        try writeUnknown(report);

        return 1;
    };
    try writeNode(report, chain[0], 0, "");
    for (chain[0 .. chain.len - 1], chain[1..]) |before, node| {
        const note = for (report.graph.linksOf(before)) |link| {
            if (link.node == node) break noteOf(link.kind);
        } else "";
        try writeNode(report, node, 1, note);
    }

    return 0;
}

fn writeCycles(report: Report) WriteError!void {
    const found = try groupsOf(report);
    const groups = found.shown;
    const writer = report.terminal.writer;
    if (found.allowed_count > 0) {
        try writer.print("allowed: {d}, by .tools.callgraph.allowed_cycles\n", .{found.allowed_count});
    }
    if (groups.len == 0) {
        const none = if (found.allowed_count > 0) "no other function" else "no function";

        return writer.print("{s} is recursive\n", .{none});
    }

    for (groups, 1..) |group, number| {
        try style.print(report.terminal, .heading, "group {d}:", .{number});
        try writer.print(" {d} function{s}\n", .{ group.len, if (group.len == 1) "" else "s" });
        for (group) |node| try writeNode(report, node, 1, "");

        const chain = try report.graph.path(report.arena, group[0], group[0], graph_file.calls) orelse continue;
        try writer.writeAll("  one way round: ");
        for (chain, 0..) |node, index| {
            if (index > 0) try writer.writeAll(" -> ");
            try writer.writeAll(shortName(report.program.nodes[@backingInt(node)]));
        }
        try writer.writeByte('\n');
    }
}

fn writeSummary(report: Report) WriteError!void {
    var files: std.StringHashMapUnmanaged(void) = .empty;
    var function_count: usize = 0;
    var indirect_count: usize = 0;
    for (report.program.nodes) |node| {
        indirect_count += node.indirect_call_count;
        if (node.kind != .function) continue;
        function_count += 1;
        if (node.source) |source| try files.put(report.arena, source.file, {});
    }
    const groups = try groupsOf(report);
    var may_count: usize = 0;
    for (report.program.edges) |edge| may_count += @intFromBool(edge.kind == .may_call);

    try report.terminal.writer.print(
        \\functions: {d} in {d} files
        \\calls and references: {d}
        \\calls that a value may make: {d}
        \\calls through a value, with no known target: {d}
        \\recursive groups: {d}
        \\
    , .{
        function_count, files.count(),  report.program.edges.len - may_count,
        may_count,      indirect_count, groups.shown.len,
    });
    if (groups.allowed_count > 0) {
        try report.terminal.writer.print("allowed recursive groups: {d}\n", .{groups.allowed_count});
    }
    try writeMostCalled(report);
}

/// A function and the number of others that use it.
const Called = struct {
    node: NodeIndex,
    caller_count: usize,

    fn isMore(_: void, a: Called, b: Called) bool {
        if (a.caller_count != b.caller_count) return a.caller_count > b.caller_count;

        return @backingInt(a.node) < @backingInt(b.node);
    }
};

/// The functions with the most callers, where a change has the widest effect. A
/// function with one caller is not in the list.
fn writeMostCalled(report: Report) WriteError!void {
    const back = try reversed(report);
    var called: std.ArrayList(Called) = .empty;
    for (report.program.nodes, 0..) |node, index| {
        if (node.kind != .function) continue;
        const node_index: NodeIndex = @fromBackingInt(@intCast(index));
        // Two kinds of edge can come from one caller.
        var callers: std.AutoHashMapUnmanaged(NodeIndex, void) = .empty;
        for (back.linksOf(node_index)) |link| {
            if (link.node == node_index or link.kind == .may_call) continue;
            try callers.put(report.arena, link.node, {});
        }
        if (callers.count() > 1) {
            try called.append(report.arena, .{ .node = node_index, .caller_count = callers.count() });
        }
    }
    if (called.items.len == 0) return;
    std.mem.sort(Called, called.items, {}, Called.isMore);

    try style.print(report.terminal, .heading, "most callers:", .{});
    try report.terminal.writer.writeByte('\n');
    for (called.items[0..@min(listed_max, called.items.len)]) |found| {
        var buffer: [32]u8 = undefined;
        const note = std.fmt.bufPrint(&buffer, "{d} callers", .{found.caller_count}) catch unreachable; // 32 bytes hold it.
        try writeNode(report, found.node, 1, note);
    }
}

test {
    _ = @import("tests/report_test.zig");
}
