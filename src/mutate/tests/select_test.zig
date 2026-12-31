const std = @import("std");
const select = @import("../select.zig");
const sites = @import("../sites.zig");

const hunkLines = select.hunkLines;
const onePerLine = select.onePerLine;

const testing = std.testing;

test "hunk headers give the new lines" {
    try testing.expectEqualDeep(sites.Lines{ .first = 3, .last = 6 }, hunkLines("@@ -1,2 +3,4 @@ fn f()").?);
    try testing.expectEqualDeep(sites.Lines{ .first = 7, .last = 7 }, hunkLines("@@ -7 +7 @@").?);
    try testing.expectEqual(null, hunkLines("@@ -7,3 +6,0 @@"));
    try testing.expectEqual(null, hunkLines("+a line"));
}

test "one mutant for each line, the most useful one" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const base: sites.Mutant = .{
        .id = 1,
        .kind = .statement,
        .line = 4,
        .line_last = 4,
        .column = 1,
        .before = "",
        .after = "",
        .line_text = "",
        .constant = false,
    };
    var other = base;
    other.id = 2;
    other.kind = .boundary;
    var deselected: sites.Ids = .empty;

    try onePerLine(arena.allocator(), &.{ base, other }, &deselected);

    try testing.expect(deselected.contains(1) and !deselected.contains(2));
}
