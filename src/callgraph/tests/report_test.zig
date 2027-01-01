const std = @import("std");
const testing = std.testing;
const air = @import("../air.zig");
const report = @import("../report.zig");

fn function(name: []const u8, line: u32) air.Node {
    return .{ .name = name, .source = .{ .module = "", .file = "src/a.zig", .line = line }, .kind = .function };
}

fn edge(from: u32, to: u32, kind: air.EdgeKind) air.Edge {
    return .{ .from = @fromBackingInt(from), .to = @fromBackingInt(to), .kind = kind };
}

/// `main` calls `a.run`, which calls itself and has the address of `b.run`.
const program: air.Program = .{
    .nodes = &.{ function("root/main", 1), function("root/a.run", 5), function("root/b.run", 9) },
    .edges = &.{ edge(0, 1, .call), edge(1, 1, .call), edge(1, 2, .reference) },
};

fn expectReport(expected: []const u8, code: u8, query: report.Query) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var output: std.Io.Writer.Allocating = .init(arena.allocator());
    const terminal: std.Io.Terminal = .{ .writer = &output.writer, .mode = .no_color };

    try testing.expectEqual(code, try report.write(arena.allocator(), terminal, program, query, .{ .depth = 2 }));
    try testing.expectEqualStrings(expected, output.written());
}

test "callees are a tree, and a repeated function has no branches" {
    try expectReport(
        \\main  src/a.zig:1
        \\└─ a.run  src/a.zig:5
        \\   ├─ a.run  src/a.zig:5
        \\   └─ b.run  src/a.zig:9  reference
        \\
    , 0, .{ .callees = "main" });
}

test "callers go the other way" {
    try expectReport(
        \\b.run  src/a.zig:9
        \\└─ a.run  src/a.zig:5  reference
        \\   ├─ main  src/a.zig:1
        \\   └─ a.run  src/a.zig:5
        \\
    , 0, .{ .callers = "b.run" });
}

test "a name that two functions end with gives both, and an unknown name none" {
    try expectReport(
        \\error: run can be each of these. Give more of the name:
        \\  a.run  src/a.zig:5
        \\  b.run  src/a.zig:9
        \\
    , 1, .{ .callers = "run" });
    try expectReport("error: the graph has no function named other\n", 1, .{ .callees = "other" });
}

test "path shows each step and its kind" {
    try expectReport(
        \\main  src/a.zig:1
        \\  a.run  src/a.zig:5
        \\  b.run  src/a.zig:9  reference
        \\
    , 0, .{ .path = .{ .from = "main", .to = "b.run" } });
    try expectReport("there is no path\n", 1, .{ .path = .{ .from = "b.run", .to = "main" } });
}

test "cycles and summary count the recursive function" {
    try expectReport(
        \\group 1: 1 function
        \\  a.run  src/a.zig:5
        \\  one way round: a.run -> a.run
        \\
    , 0, .cycles);
    try expectReport(
        \\functions: 3 in 1 files
        \\calls and references: 3
        \\calls that a value may make: 0
        \\calls through a value, with no known target: 0
        \\recursive groups: 1
        \\
    , 0, .summary);
}

test "writeUnused lists both kinds and the builds" {
    var output: std.Io.Writer.Allocating = .init(testing.allocator);
    defer output.deinit();
    const terminal: std.Io.Terminal = .{ .writer = &output.writer, .mode = .no_color };
    try report.writeUnused(terminal, .{
        .unused = &.{.{ .name = "dead", .path = "src/a.zig", .line = 3, .is_pub = true }},
        .not_compiled = &.{},
    }, &.{ "install", "test" });

    try testing.expectEqualStrings(
        \\unused: 1  no build compiles them, and no code names them
        \\  dead  src/a.zig:3  pub
        \\not compiled: 0
        \\checked: a Debug build of `zig build install` `zig build test`. Check each one before you remove it.
        \\
    , output.written());
}

test "write leaves out a group that is recursive on purpose" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var output: std.Io.Writer.Allocating = .init(arena.allocator());
    const terminal: std.Io.Terminal = .{ .writer = &output.writer, .mode = .no_color };
    _ = try report.write(arena.allocator(), terminal, program, .cycles, .{ .allowed_cycles = &.{"a.run"} });

    try testing.expectEqualStrings(
        \\allowed: 1, by .tools.callgraph.allowed_cycles
        \\no other function is recursive
        \\
    , output.written());
}

test "write says why there is no answer on the terminal for problems" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var output: std.Io.Writer.Allocating = .init(arena.allocator());
    var problems: std.Io.Writer.Allocating = .init(arena.allocator());
    const terminal: std.Io.Terminal = .{ .writer = &output.writer, .mode = .no_color };
    const options: report.Options = .{ .problems = .{ .writer = &problems.writer, .mode = .no_color } };
    const code = try report.write(arena.allocator(), terminal, program, .{ .callers = "run" }, options);

    try testing.expectEqual(1, code);
    try testing.expectEqualStrings("", output.written());
    try testing.expect(std.mem.startsWith(u8, problems.written(), "error: run can be each of these."));
    try testing.expect(std.mem.find(u8, problems.written(), "b.run  src/a.zig:9") != null);
}

test "writeIncomplete names the steps that failed, and says nothing when none did" {
    var output: std.Io.Writer.Allocating = .init(testing.allocator);
    defer output.deinit();
    const terminal: std.Io.Terminal = .{ .writer = &output.writer, .mode = .no_color };
    try report.writeIncomplete(terminal, &.{});
    try report.writeIncomplete(terminal, &.{"test"});

    try testing.expectEqualStrings(
        "incomplete: `zig build test` failed, so functions and calls can be missing\n",
        output.written(),
    );
}

test "an unknown name gives the near names" {
    try expectReport(
        \\error: the graph has no function named mian
        \\
    , 1, .{ .callees = "mian" });
    try expectReport(
        \\error: the graph has no function named mainn
        \\Near names:
        \\  main  src/a.zig:1
        \\
    , 1, .{ .callees = "mainn" });
}

test "callers show a call through a value, and say which calls have no target" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var caller = function("root/a", 1);
    caller.indirect_call_count = 2;
    const possible: air.Program = .{
        .nodes = &.{ caller, function("root/b", 5) },
        .edges = &.{edge(0, 1, .may_call)},
    };
    var output: std.Io.Writer.Allocating = .init(arena.allocator());
    const terminal: std.Io.Terminal = .{ .writer = &output.writer, .mode = .no_color };
    _ = try report.write(arena.allocator(), terminal, possible, .{ .callers = "b" }, .{});

    try testing.expectEqualStrings(
        \\b  src/a.zig:5
        \\└─ a  src/a.zig:1  may call
        \\note: calls through a value with no known target: 2. The answer can be incomplete.
        \\
    , output.written());
}
