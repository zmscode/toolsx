const std = @import("std");
const docs = @import("../docs.zig");
const testing = std.testing;

test "route finds the four files of Zig" {
    try testing.expectEqualStrings("index.html", docs.route("/").?.name);
    try testing.expectEqualStrings("main.js", docs.route("/main.js").?.name);
    try testing.expectEqualStrings("application/wasm", docs.route("/main.wasm").?.content_type);
    try testing.expectEqualStrings("sources.tar", docs.route("/sources.tar?x=1").?.name);
}

test "route refuses all other paths" {
    for ([_][]const u8{ "", "/index.html", "/../build.zig", "/main.js/", "//" }) |target| {
        try testing.expectEqual(null, docs.route(target));
    }
}

test "route finds the files of the theme" {
    try testing.expect(docs.route("/theme.css").?.embedded != null);
    try testing.expect(docs.route("/fonts/mono-bold.woff2").?.embedded != null);
    try testing.expect(docs.route("/phosphor.css").?.embedded != null);
    try testing.expect(docs.route("/fonts/phosphor.woff2").?.embedded != null);
    try testing.expectEqual(null, docs.route("/fonts/OFL-mono.txt"));
}

test "overviewName accepts only the name of a module" {
    try testing.expectEqualStrings("math", docs.overviewName("/overview/math.md").?);
    const refused = [_][]const u8{
        "/overview/.md",      "/overview/../build.md", "/overview/a/b.md",
        "/overview/math.zig", "/math.md",
    };
    for (refused) |target| try testing.expectEqual(null, docs.overviewName(target));
}

test "isQuit accepts only the request of the close button" {
    const marked = [_]std.http.Header{.{ .name = "X-Stdx-Docs", .value = "quit" }};
    try testing.expect(docs.isQuit(.POST, "/quit", &marked));
    try testing.expect(!docs.isQuit(.GET, "/quit", &marked));
    try testing.expect(!docs.isQuit(.POST, "/", &marked));
    try testing.expect(!docs.isQuit(.POST, "/quit", &.{}));
}

test "withTheme adds the theme at the end of the head" {
    const page = try docs.withTheme(testing.allocator, "<head><title>a</title></head><body>");
    defer testing.allocator.free(page);
    const link = std.mem.find(u8, page, "/theme.css").?;

    try testing.expect(link > std.mem.find(u8, page, "</title>").?);
    try testing.expect(link < std.mem.find(u8, page, "</head>").?);

    const bare = try docs.withTheme(testing.allocator, "no head");
    defer testing.allocator.free(bare);
    try testing.expectEqualStrings("no head", bare);
}
