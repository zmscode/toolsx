const std = @import("std");
const testing = std.testing;
const check = @import("../check.zig");
const config = @import("../config.zig");

const every_rule: config.Rules = .{
    .module_comment = .reject,
    .declarations = .reject,
    .members = .reject,
    .parameters = .reject,
    .private_globals = .warn,
    .examples = .warn,
};

/// The rules that `source` breaks, and the line of each.
fn expectFindings(
    rules: config.Rules,
    source: [:0]const u8,
    expected: []const struct { check.Rule, usize },
) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const findings = try check.checkSource(arena.allocator(), rules, source);

    for (findings[0..@min(findings.len, expected.len)], expected[0..@min(findings.len, expected.len)]) |found, wanted| {
        try testing.expectEqual(wanted[0], found.rule);
        try testing.expectEqual(wanted[1], found.line);
    }
    try testing.expectEqual(expected.len, findings.len);
}

test "a file with each comment has no finding" {
    try expectFindings(every_rule,
        \\//! A file.
        \\
        \\const std = @import("std");
        \\const Allocator = std.mem.Allocator;
        \\pub const Io = std.Io;
        \\
        \\/// A limit.
        \\const count_max = 3;
        \\
        \\/// Adds one.
        \\///
        \\/// ```zig
        \\/// _ = add(1);
        \\/// ```
        \\pub fn add(
        \\    /// The number.
        \\    number: u32,
        \\) u32 {
        \\    return number + 1;
        \\}
        \\
        \\pub fn main() void {}
    , &.{});
}

test "a public declaration and a file need a comment" {
    try expectFindings(every_rule,
        \\pub const limit = 3;
        \\var count: u32 = 0;
        \\pub fn run(self: u32) void {}
    , &.{
        .{ .module_comment, 1 }, .{ .declarations, 1 }, .{ .private_globals, 2 },
        .{ .declarations, 3 },   .{ .examples, 3 },     .{ .parameters, 3 },
    });
}

test "fields, tags and error names of a public type need a comment" {
    try expectFindings(.{ .members = .reject },
        \\pub const Color = enum {
        \\    red,
        \\    /// Grass.
        \\    green,
        \\    _,
        \\};
        \\pub const Error = error{
        \\    /// Full.
        \\    Full,
        \\    Empty,
        \\} || error{Closed};
        \\const Private = struct { field: u32 };
        \\pub const Pair = struct { u32, u32 };
    , &.{ .{ .members, 2 }, .{ .members, 10 }, .{ .members, 11 } });
}

test "the type that a function returns is checked" {
    try expectFindings(.{ .declarations = .reject, .members = .reject },
        \\/// A list.
        \\pub fn List(comptime T: type) type {
        \\    return struct {
        \\        items: []T,
        \\        pub fn clear() void {}
        \\    };
        \\}
    , &.{ .{ .members, 4 }, .{ .declarations, 5 } });
}

test "a comment with a reason allows one finding" {
    try expectFindings(.{ .declarations = .reject },
        \\// docs:allow declarations: the name says all
        \\pub const one = 1;
        \\// docs:allow declarations:
        \\pub const two = 2;
    , &.{.{ .declarations, 4 }});
}

test "a file that does not parse is an error" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    try testing.expectError(error.ParseFailed, check.checkSource(arena.allocator(), every_rule, "pub const = ;"));
}

test "isTestFile finds the test files" {
    var directory = testing.tmpDir(.{});
    defer directory.cleanup();

    try testing.expect(check.isTestFile(testing.io, directory.dir, "src/a_test.zig"));
    try testing.expect(check.isTestFile(testing.io, directory.dir, "src/tests/helper.zig"));
    try testing.expect(!check.isTestFile(testing.io, directory.dir, "src/testing/helper.zig"));
}

test "isTestFile keeps the files of a module named tests" {
    var directory = testing.tmpDir(.{});
    defer directory.cleanup();
    try directory.dir.createDirPath(testing.io, "src/tests/more/tests");
    try directory.dir.writeFile(testing.io, .{ .sub_path = "src/tests/tests.zig", .data = "" });

    try testing.expect(!check.isTestFile(testing.io, directory.dir, "src/tests/tests.zig"));
    try testing.expect(!check.isTestFile(testing.io, directory.dir, "src/tests/runner.zig"));
    try testing.expect(check.isTestFile(testing.io, directory.dir, "src/tests/runner_test.zig"));
    // A `tests` directory inside it has test files.
    try testing.expect(check.isTestFile(testing.io, directory.dir, "src/tests/more/tests/helper.zig"));
}
