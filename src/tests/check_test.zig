const std = @import("std");
const testing = std.testing;
const check = @import("../check.zig");

test "chooseChecks runs each check when there are no names" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const checks = try check.chooseChecks(arena.allocator(), &.{});

    try testing.expectEqualSlices(check.Check, &.{ .@"fmt-check", .lint, .@"test", .@"unrun-tests" }, checks);
}

test "chooseChecks keeps the order of the names" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const checks = try check.chooseChecks(arena.allocator(), &.{ "test", "lint" });

    try testing.expectEqualSlices(check.Check, &.{ .@"test", .lint }, checks);
}

test "withoutRepeats keeps the first of each check, in order" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const checks = try check.withoutRepeats(arena.allocator(), &.{ .@"test", .lint, .@"test", .lint });

    try testing.expectEqualSlices(check.Check, &.{ .@"test", .lint }, checks);
}
