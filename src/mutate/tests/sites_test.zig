const std = @import("std");
const sites = @import("../sites.zig");

const Kind = sites.Kind;
const generate = sites.generate;
const applyAlone = sites.applyAlone;

const testing = std.testing;

fn expectMutants(source: [:0]const u8, expected: []const Kind) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const result = try generate(arena.allocator(), source, 1, &.empty);
    var kinds: std.ArrayList(Kind) = .empty;
    for (result.mutants) |mutant| try kinds.append(arena.allocator(), mutant.kind);

    try testing.expectEqualSlices(Kind, expected, kinds.items);
}

test "finds operator mutants only in code that runs" {
    try expectMutants("const a = 1 < 2;", &.{});
    try expectMutants("test { _ = 1 < 2; }", &.{});
    try expectMutants("fn T() type { return if (1 < 2) u8 else u16; }", &.{});
    try expectMutants("fn f(a: u32) bool { return a < 2; }", &.{.boundary});
    try expectMutants("fn f(a: u32) u32 { return a + 1; }", &.{.arithmetic});
}

test "a condition has one mutant when its operator already negates it" {
    try expectMutants("fn f(a: u32) void { if (a == 1) g(); }", &.{ .equality, .statement });
    try expectMutants("fn f(a: u32) void { if (a < 1) g(); }", &.{ .condition, .boundary, .statement });
}

test "no mutant removes a write of undefined" {
    try expectMutants("fn f(a: *u32, b: []u8) void { a.* = undefined; @memset(b, undefined); }", &.{});
    try expectMutants("fn f(a: *u32, b: []u8) void { a.* = 1; @memset(b, 0); }", &.{ .statement, .statement });
}

test "loop counters and loop literals make no mutant that only hangs" {
    try expectMutants("fn f() void { var i: u8 = 0; while (i < 3) : (i += 1) {} }", &.{ .boundary, .arithmetic });
    try expectMutants("fn f() void { while (true) {} }", &.{});
}

test "applyAlone changes only one mutant and keeps the tree" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const source = "fn f(a: bool, b: bool, c: bool) bool { return a or b or c; }";

    const changed = try applyAlone(arena.allocator(), source, 5, 5);

    try testing.expectEqualStrings("fn f(a: bool, b: bool, c: bool) bool { return ((a or b) and (c)); }", changed);
}

test "no mutant for a test that the compiler makes" {
    try expectMutants("fn f(comptime a: u8) void { if (a == 1) {} }", &.{});
    try expectMutants("const b = 2; fn f() bool { return b > 1; }", &.{});
    try expectMutants("const b = 2; fn f(a: u8) bool { return a > b; }", &.{.boundary});
    try expectMutants("const s = @import(\"std\"); fn f(a: u8) void { if (s.ascii.isUpper(a)) {} }", &.{.condition});
    try expectMutants("fn f(a: u8) bool { return 'a' <= a; }", &.{.boundary});
    try expectMutants("const h = 2; fn f(a: u8) bool { return a < h + h; }", &.{ .boundary, .arithmetic });
}

test "marks arithmetic on constants" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const source = "const n = 3; fn f(a: u32) u32 { return a + (1 << n) - 1; }";
    const constant = "const n = 3; fn f() u32 { return (1 << n) - 1; }";
    const mixed = try generate(arena.allocator(), source, 1, &.empty);
    const all = try generate(arena.allocator(), constant, 1, &.empty);
    const typed = "fn f() u64 { return @as(u64, 1) << 40 | std.math.maxInt(u32) - 1; }";
    const cast = try generate(arena.allocator(), "const std = 0; " ++ typed, 1, &.empty);

    for (mixed.mutants) |mutant| try testing.expect(!mutant.constant);
    try testing.expectEqual(@as(usize, 1), all.mutants.len);
    try testing.expect(all.mutants[0].constant);
    try testing.expect(cast.mutants[0].constant);
}

test "no helper has a name that a file can declare" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const source = "const a = 1; fn f(b: u32) u32 { var x = b; x += a; if (x < 2) return !true; return x; }";

    const result = try generate(arena.allocator(), source, 1, &.empty);

    // A helper parameter with a name such as `a` shadows the declaration, and fails.
    for ([_][]const u8{ "(a:", " b:", "(id:", "comptime id", " differs:", "const rt ", "const T " }) |name| {
        try testing.expect(std.mem.find(u8, result.source[std.mem.find(u8, result.source, "inline fn").?..], name) == null);
    }
}

test "keeps the line numbers" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const source = "fn f(a: bool, b: bool) bool {\n    return a and\n        b;\n}\n";

    const result = try generate(arena.allocator(), source, 1, &.empty);
    const tail = std.mem.find(u8, result.source, "\n\ninline fn").?;

    try testing.expectEqual(
        std.mem.countScalar(u8, source, '\n'),
        std.mem.countScalar(u8, result.source[0..tail], '\n'),
    );
}
