const std = @import("std");
const testing = std.testing;
const project = @import("../project.zig");

test "parseManifest reads the name and the paths" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const manifest = try project.parseManifest(arena.allocator(),
        \\.{
        \\    .name = .app,
        \\    .fingerprint = 0x1234,
        \\    .dependencies = .{ .other = .{ .path = "../other" } },
        \\    .paths = .{ "build.zig", "src" },
        \\}
    );

    try testing.expectEqualStrings("app", manifest.name.?);
    try testing.expectEqual(2, manifest.paths.len);
    try testing.expectEqualStrings("src", manifest.paths[1]);
}

test "parseManifest refuses text that is not ZON" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    try testing.expectError(error.InvalidManifest, project.parseManifest(arena.allocator(), ".{ .name = }"));
}

test "defaultRoot prefers src/root.zig" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    // The tests run in the directory of toolsx, which has `src/main.zig` only.
    const root = try project.defaultRoot(arena.allocator(), testing.io, .{ .name = "toolsx" });

    try testing.expectEqualStrings("src/main.zig", root.?);
}

test "isExcluded matches a path and what is inside it" {
    const excluded: []const []const u8 = &.{ "./src/generated/", "vendor" };

    try std.testing.expect(project.isExcluded("src/generated/a.zig", excluded));
    try std.testing.expect(project.isExcluded("vendor", excluded));
    try std.testing.expect(!project.isExcluded("vendored.zig", excluded));
}
