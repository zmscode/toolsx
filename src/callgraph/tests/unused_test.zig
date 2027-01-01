const std = @import("std");
const testing = std.testing;
const air = @import("../air.zig");
const unused = @import("../unused.zig");

const text =
    \\pub fn main() void {
    \\    used();
    \\    if (false) windowsOnly();
    \\    inner();
    \\}
    \\fn used() void {}
    \\fn windowsOnly() void {}
    \\inline fn inner() void {}
    \\fn List(comptime T: type) type {
    \\    return T;
    \\}
    \\const L = List(u8);
    \\fn dead() void {
    \\    dead();
    \\}
    \\pub fn api() void {}
    \\const S = struct {
    \\    fn used() void {}
    \\    fn byName() void {}
    \\};
    \\const n = @field(S, "byName");
    \\
;

fn compiledAt(name: []const u8, line: u32) air.Node {
    return .{ .name = name, .source = .{ .module = "", .file = "src/a.zig", .line = line }, .kind = .function };
}

fn expectNames(expected: []const []const u8, actual: []const unused.Function) !void {
    try testing.expectEqual(expected.len, actual.len);
    for (expected, actual) |name, function| try testing.expectEqualStrings(name, function.name);
}

test "find separates what no code names from what is only not compiled" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const program: air.Program = .{
        .nodes = &.{
            compiledAt("root/a.main", 1),
            compiledAt("root/a.used", 6),
            .{ .name = "root/a.inner", .source = null, .kind = .function },
        },
        .edges = &.{},
    };
    const result = try unused.find(arena.allocator(), &.{.{ .path = "src/a.zig", .text = text }}, program);

    // `S.used` has the name of a used function, so it is not called unused.
    try expectNames(&.{ "dead", "api" }, result.unused);
    try expectNames(&.{ "windowsOnly", "used", "byName" }, result.not_compiled);
    try testing.expectEqual(13, result.unused[0].line);
    try testing.expect(result.unused[1].is_pub);
}

test "find rejects a file that is not Zig" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const files = [_]unused.File{.{ .path = "src/a.zig", .text = "fn (" }};

    try testing.expectError(error.ParseFailed, unused.find(arena.allocator(), &files, .{ .nodes = &.{}, .edges = &.{} }));
}

test "without leaves out the functions that the user says are used" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const functions = [_]unused.Function{
        .{ .name = "a", .path = "src/a.zig", .line = 1, .is_pub = true },
        .{ .name = "b", .path = "src/a.zig", .line = 2, .is_pub = false },
        .{ .name = "c", .path = "src/a.zig", .line = 3, .is_pub = false },
    };
    const result: unused.Result = .{ .unused = &functions, .not_compiled = &.{} };
    const roots = [_][]const u8{ "a", "src/a.zig:b", "src/other.zig:c" };
    const kept = try unused.without(arena.allocator(), result, &roots);

    try expectNames(&.{"c"}, kept.unused);
}
