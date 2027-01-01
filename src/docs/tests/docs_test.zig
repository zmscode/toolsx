const std = @import("std");
const docs = @import("../docs.zig");
const testing = std.testing;

test "route finds the two files of Zig" {
    try testing.expectEqualStrings("application/wasm", docs.route("/main.wasm").?.content_type);
    try testing.expectEqualStrings("sources.tar", docs.route("/sources.tar?x=1").?.name);
    try testing.expectEqual(null, docs.route("/main.wasm").?.embedded);
}

test "route refuses all other paths" {
    for ([_][]const u8{ "", "/index.html", "/main.js", "/../build.zig", "/app.js/", "//", "/LICENSES.txt" }) |target| {
        try testing.expectEqual(null, docs.route(target));
    }
}

test "the page loads only files that the server has" {
    const page = docs.route("/").?.embedded.?;
    for ([_][]const u8{ "/app.js", "/index.css" }) |path| {
        try testing.expect(std.mem.find(u8, page, path) != null);
        try testing.expect(docs.route(path).?.embedded != null);
    }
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

test "importsModule finds an import by name" {
    try testing.expect(docs.importsModule(
        \\pub const bench = @import("bench");
    ));
}

test "importsModule ignores files, comments and the modules of each program" {
    try testing.expect(!docs.importsModule(
        \\// @import("bench")
        \\const std = @import("std");
        \\const builtin = @import("builtin");
        \\const root = @import("root");
        \\const a = @import("a.zig");
        \\const manifest = @import("build.zig.zon");
        \\const text = "@import(\"bench\")";
    ));
}
