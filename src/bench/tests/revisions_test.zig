const std = @import("std");
const testing = std.testing;
const revisions = @import("../revisions.zig");

test "the line of a commit in the list has its id, date and title" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    // 2027-01-01T12:00:00Z.
    const time: std.Io.Timestamp = .fromNanoseconds(1_798_804_800 * std.time.ns_per_s);

    const jj = try revisions.pickLabel(arena.allocator(), .{
        .id = "0123456789",
        .short_id = "01234567",
        .change_id = "yxqnkxpr",
        .time = time,
        .subject = "Add a list",
    });
    const git = try revisions.pickLabel(arena.allocator(), .{
        .id = "0123456789",
        .short_id = "01234567",
        .change_id = null,
        .time = time,
        .subject = "Add a list",
    });

    try testing.expectEqualStrings("yxqnkxpr  2027-01-01  Add a list", jj);
    try testing.expectEqualStrings("01234567  2027-01-01  Add a list", git);
}
