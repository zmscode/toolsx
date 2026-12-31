const std = @import("std");
const testing = std.testing;
const check = @import("../check.zig");

test "chooseChecks runs each check when there are no names" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const checks = try check.chooseChecks(arena.allocator(), &.{});

    try testing.expectEqualSlices(check.Check, &.{ .lint, .tests }, checks);
}

test "chooseChecks keeps the order of the names" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const checks = try check.chooseChecks(arena.allocator(), &.{ "tests", "lint" });

    try testing.expectEqualSlices(check.Check, &.{ .tests, .lint }, checks);
}

test "withoutRepeats keeps the first of each check, in order" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const checks = try check.withoutRepeats(arena.allocator(), &.{ .tests, .lint, .tests, .lint });

    try testing.expectEqualSlices(check.Check, &.{ .tests, .lint }, checks);
}
