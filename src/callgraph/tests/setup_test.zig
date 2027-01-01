const std = @import("std");
const testing = std.testing;
const setup = @import("../setup.zig");

test "directory takes XDG_CACHE_HOME, then HOME" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const cached = (try setup.directory(arena.allocator(), "/c", "/h", "1.2.3")).?;
    try testing.expect(std.mem.startsWith(u8, cached, "/c/toolsx/zig-air/1.2.3-"));

    const home = (try setup.directory(arena.allocator(), null, "/h", "1.2.3")).?;
    try testing.expect(std.mem.startsWith(u8, home, "/h/.cache/toolsx/zig-air/1.2.3-"));
}

test "directory ignores a relative XDG_CACHE_HOME, and needs a place" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const found = (try setup.directory(arena.allocator(), "c", "/h", "1.2.3")).?;
    try testing.expect(std.mem.startsWith(u8, found, "/h/.cache/"));
    try testing.expectEqual(null, try setup.directory(arena.allocator(), null, null, "1.2.3"));
    try testing.expectEqual(null, try setup.directory(arena.allocator(), "", "", "1.2.3"));
}
