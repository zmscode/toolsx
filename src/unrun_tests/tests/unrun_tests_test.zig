const std = @import("std");
const testing = std.testing;
const unrun = @import("../unrun_tests.zig");

/// One file of a project for `markRun`, with no test that ran yet.
fn sourceFile(
    full_path: []const u8,
    tests: []const unrun.Test,
    ran: []bool,
) unrun.Source {
    @memset(ran, false);

    return .{ .path = full_path, .full_path = full_path, .tests = tests, .ran = ran };
}

fn testBlock(chain: []const []const u8, leaf: []const u8) unrun.Test {
    return .{ .leaf = leaf, .chain = chain, .line = 1, .allowed = false };
}

fn expectTest(found: unrun.Test, chain: []const []const u8, leaf: []const u8, line: usize) !void {
    try testing.expectEqualStrings(leaf, found.leaf);
    try testing.expectEqual(chain.len, found.chain.len);
    for (chain, found.chain) |expected, actual| try testing.expectEqualStrings(expected, actual);
    try testing.expectEqual(line, found.line);
}

test "finds each kind of test with its types and its line" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const tests = try unrun.findTests(arena.allocator(),
        \\test "first" {}
        \\test {}
        \\const Outer = struct {
        \\    test add {}
        \\    test {}
        \\    fn List(comptime T: type) type {
        \\        return struct {
        \\            test "in \"list\"" {}
        \\        };
        \\    }
        \\    fn add() void {}
        \\};
        \\test {}
    );

    try testing.expectEqual(6, tests.len);
    try expectTest(tests[0], &.{}, "test.first", 1);
    try expectTest(tests[1], &.{}, "test_0", 2);
    try expectTest(tests[2], &.{"Outer"}, "decltest.add", 4);
    try expectTest(tests[3], &.{"Outer"}, "test_0", 5);
    try expectTest(tests[4], &.{ "Outer", "List" }, "test.in \"list\"", 8);
    try expectTest(tests[5], &.{}, "test_1", 13);
}

test "names a type only from the constant that holds it" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const tests = try unrun.findTests(arena.allocator(),
        \\pub const Typed: type = struct {
        \\    test "a" {}
        \\};
        \\const list = .{ .field = struct {
        \\    test "b" {}
        \\} };
        \\const @"my type" = union {
        \\    x: u8,
        \\    test "c" {}
        \\};
    );

    try expectTest(tests[0], &.{"Typed"}, "test.a", 2);
    try expectTest(tests[1], &.{}, "test.b", 5);
    try expectTest(tests[2], &.{"my type"}, "test.c", 9);
}

test "an exception comment needs a reason, and counts for one test" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const tests = try unrun.findTests(arena.allocator(),
        \\// unrun-tests:allow: a fixture for the parser
        \\test "comment above" {}
        \\test "same line" {} // unrun-tests:allow: needs a network
        \\test "next line" {}
        \\// unrun-tests:allow:
        \\test "no reason" {}
    );

    try testing.expect(tests[0].allowed);
    try testing.expect(tests[1].allowed);
    try testing.expect(!tests[2].allowed);
    try testing.expect(!tests[3].allowed);
}

test "a file that does not parse is an error" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    try testing.expectError(error.ParseFailed, unrun.findTests(arena.allocator(), "const x = ;"));
}

test "splits a compiled name into types and test" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const cases = [_]struct { rest: []const u8, chain: []const []const u8, leaf: []const u8 }{
        .{ .rest = "test.plain", .chain = &.{}, .leaf = "test.plain" },
        .{ .rest = "test.a.b (c) \"d\"", .chain = &.{}, .leaf = "test.a.b (c) \"d\"" },
        .{ .rest = "Nested.Deeper.test_0", .chain = &.{ "Nested", "Deeper" }, .leaf = "test_0" },
        .{ .rest = "List(u32).test.in list", .chain = &.{"List"}, .leaf = "test.in list" },
        .{ .rest = "Pair(3,\"x.y) z\"[0..6]).test.pair", .chain = &.{"Pair"}, .leaf = "test.pair" },
        .{ .rest = "Blk__struct_882.test.in blk", .chain = &.{"Blk"}, .leaf = "test.in blk" },
        .{ .rest = "test_runner.decltest.add", .chain = &.{"test_runner"}, .leaf = "decltest.add" },
    };

    for (cases) |case| {
        const compiled = (try unrun.splitName(arena.allocator(), case.rest)).?;
        try testing.expectEqualStrings(case.leaf, compiled.leaf);
        try testing.expectEqual(case.chain.len, compiled.chain.len);
        for (case.chain, compiled.chain) |expected, actual| {
            try testing.expectEqualStrings(expected, actual);
        }
    }
    try testing.expectEqual(null, try unrun.splitName(arena.allocator(), "no test part"));
}

test "marks the tests that a program has" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const root_tests = [_]unrun.Test{
        testBlock(&.{}, "test.plain"),
        testBlock(&.{"Used"}, "test.same"),
        testBlock(&.{"Unused"}, "test.same"),
        testBlock(&.{"List"}, "test.in list"),
    };
    const dir_tests = [_]unrun.Test{testBlock(&.{}, "test.in dir")};
    const lazy_tests = [_]unrun.Test{testBlock(&.{}, "test.lazy")};
    var root_ran: [4]bool = undefined;
    var dir_ran: [1]bool = undefined;
    var lazy_ran: [1]bool = undefined;
    const sources = [_]unrun.Source{
        sourceFile("/p/src/root.zig", &root_tests, &root_ran),
        sourceFile("/p/src/sub/dir.zig", &dir_tests, &dir_ran),
        sourceFile("/p/src/lazy.zig", &lazy_tests, &lazy_ran),
    };

    try unrun.markRun(arena.allocator(), &sources, .{ .root = "/p/src/root.zig", .names = &.{
        "root.test.plain",
        "root.Used.test.same",
        "root.List(u32).test.in list",
        "root.List(u8).test.in list",
        "sub.dir.test.in dir",
    } });

    try testing.expectEqualSlices(bool, &.{ true, true, false, true }, &root_ran);
    try testing.expectEqualSlices(bool, &.{true}, &dir_ran);
    try testing.expectEqualSlices(bool, &.{false}, &lazy_ran);
}

test "a name with other types goes to the file and the test name" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    // The compiler does not put a function name before a type in it, so the types differ.
    const above_tests = [_]unrun.Test{testBlock(&.{}, "test.adds")};
    const deeper_tests = [_]unrun.Test{testBlock(&.{ "Outer", "run", "Local" }, "test.adds")};
    var above_ran: [1]bool = undefined;
    var deeper_ran: [1]bool = undefined;
    const sources = [_]unrun.Source{
        sourceFile("/p/src/math.zig", &above_tests, &above_ran),
        sourceFile("/p/src/math/tests/x.zig", &deeper_tests, &deeper_ran),
    };

    try unrun.markRun(arena.allocator(), &sources, .{ .root = "/p/src/stdx.zig", .names = &.{
        "math.tests.x.Outer.Local.test.adds",
    } });

    try testing.expectEqualSlices(bool, &.{false}, &above_ran);
    try testing.expectEqualSlices(bool, &.{true}, &deeper_ran);
}

test "a test runs when any program has it" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const tests = [_]unrun.Test{ testBlock(&.{}, "test.one"), testBlock(&.{}, "test.two") };
    var ran: [2]bool = undefined;
    const sources = [_]unrun.Source{sourceFile("/p/tools/x.zig", &tests, &ran)};

    try unrun.markRun(arena.allocator(), &sources, .{ .root = "/p/tools/x.zig", .names = &.{
        "x.test.one",
    } });
    try unrun.markRun(arena.allocator(), &sources, .{ .root = "/p/tools/tests.zig", .names = &.{
        "x.test.two",
    } });

    try testing.expectEqualSlices(bool, &.{ true, true }, &ran);
}

test "reports each test that never runs, and counts them" {
    const some = [_]unrun.Test{
        testBlock(&.{}, "test.runs"),
        .{ .leaf = "test.gone", .chain = &.{}, .line = 7, .allowed = false },
        .{ .leaf = "test.kept", .chain = &.{}, .line = 9, .allowed = true },
        .{ .leaf = "test_0", .chain = &.{}, .line = 11, .allowed = false },
    };
    const none = [_]unrun.Test{ testBlock(&.{}, "test.a"), testBlock(&.{}, "test.b") };
    var some_ran = [_]bool{ true, false, false, false };
    var none_ran = [_]bool{ false, false };
    const sources = [_]unrun.Source{
        .{ .path = "src/some.zig", .full_path = "/p/src/some.zig", .tests = &some, .ran = &some_ran },
        .{ .path = "src/none.zig", .full_path = "/p/src/none.zig", .tests = &none, .ran = &none_ran },
    };
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();

    try testing.expectEqual(4, try unrun.writeReport(&sources, .{ .writer = &out.writer, .mode = .no_color }));
    try testing.expectEqualStrings(
        \\src/some.zig:7: error: test "gone" never runs. Import its file or name its type in a `test {}` block.
        \\src/some.zig:11: error: test {} never runs. Import its file or name its type in a `test {}` block.
        \\src/none.zig: error: none of its 2 tests runs. Import the file in a `test {}` block.
        \\tests: 6, files: 2, never run: 4
        \\
    , out.written());
}
