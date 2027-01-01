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

fn git(directory: []const u8, args: []const []const u8) !void {
    var argv: std.ArrayList([]const u8) = .empty;
    defer argv.deinit(testing.allocator);
    // The test must not depend on the settings of the person who runs it.
    try argv.appendSlice(testing.allocator, &.{
        "git", "-c",                   "user.name=t", "-c",                       "user.email=t@example.com",
        "-c",  "commit.gpgsign=false", "-c",          "core.hooksPath=/dev/null",
    });
    try argv.appendSlice(testing.allocator, args);
    const result = try std.process.run(testing.allocator, testing.io, .{
        .argv = argv.items,
        .cwd = .{ .path = directory },
    });
    defer testing.allocator.free(result.stdout);
    defer testing.allocator.free(result.stderr);
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
}

test "changed lines are found with any prefix setting, and in any file name" {
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const directory = try std.fmt.allocPrint(arena.allocator(), ".zig-cache/tmp/{s}", .{temporary.sub_path});

    try git(directory, &.{ "init", "-q" });
    try git(directory, &.{ "config", "diff.noprefix", "true" });
    try git(directory, &.{ "config", "diff.mnemonicPrefix", "true" });
    try temporary.dir.writeFile(testing.io, .{ .sub_path = "a é.zig", .data = "one\n" });
    try git(directory, &.{ "add", "." });
    try git(directory, &.{ "commit", "-q", "-m", "first" });
    try temporary.dir.writeFile(testing.io, .{ .sub_path = "a é.zig", .data = "one\ntwo\n" });
    try temporary.dir.writeFile(testing.io, .{ .sub_path = "new é.zig", .data = "one\n" });

    const changes = try select.changedLines(arena.allocator(), testing.io, directory, "HEAD");

    try testing.expectEqualDeep(sites.Lines{ .first = 2, .last = 2 }, changes.get("a é.zig").?.items[0]);
    try testing.expect(changes.contains("new é.zig"));
    try testing.expectEqual(2, changes.count());
}
