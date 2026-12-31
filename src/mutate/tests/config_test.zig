const std = @import("std");
const config = @import("../config.zig");

const Config = config.Config;
const default_zon = config.default_zon;
const writeDefault = config.writeDefault;
const parse = config.parse;

const testing = std.testing;

fn expectConfig(expected: Config, source: [:0]const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var diagnostics: std.zon.parse.Diagnostics = undefined;

    try testing.expectEqualDeep(expected, try parse(arena.allocator(), source, &diagnostics));
}

test "a setting that the file leaves out keeps its default" {
    try expectConfig(.{ .jobs = 3, .optimize = .safe }, ".{ .jobs = 3, .optimize = .safe }");
}

test "a misspelled setting is an error" {
    try testing.expectError(error.ParseZon, expectConfig(.{}, ".{ .job = 3 }"));
}

test "writeDefault makes a file and does not replace one" {
    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();
    const dir = tmp_dir.dir;

    try writeDefault(testing.io, dir, "mutate.zon");
    var buffer: [1024]u8 = undefined;
    try testing.expectEqualStrings(default_zon, try dir.readFile(testing.io, "mutate.zon", &buffer));
    try testing.expectError(error.PathAlreadyExists, writeDefault(testing.io, dir, "mutate.zon"));
}

// `default_zon` is written by hand, so this finds a setting that is absent or out of date.
test "default_zon changes nothing, and shows each setting with its default" {
    const text = default_zon;
    try expectConfig(.{}, text);

    var source: std.ArrayList(u8) = .empty;
    defer source.deinit(testing.allocator);
    var shown: usize = 0;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        const is_setting = std.mem.startsWith(u8, line, "    // .") and std.mem.endsWith(u8, line, ",");
        if (is_setting) shown += 1;
        try source.appendSlice(testing.allocator, if (is_setting) line["    // ".len..] else line);
        try source.append(testing.allocator, '\n');
    }

    try testing.expectEqual(@typeInfo(Config).@"struct".field_names.len, shown);
    const uncommented = try testing.allocator.dupeSentinel(u8, source.items, 0);
    defer testing.allocator.free(uncommented);
    try expectConfig(.{}, uncommented);
}
