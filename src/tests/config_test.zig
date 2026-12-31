const std = @import("std");
const testing = std.testing;
const zon = @import("stdx").zon;
const config = @import("../config.zig");
const lint = @import("../lint/lint.zig");

const Config = config.Config;

fn expectConfig(expected: Config, source: []const u8) !void {
    const parsed = try zon.parse(Config, testing.allocator, source, .{});
    defer parsed.deinit();

    try testing.expectEqualDeep(expected, parsed.value);
}

test "a setting that the file leaves out keeps its default" {
    try expectConfig(.{ .mutate = .{ .jobs = 3 } }, ".{ .mutate = .{ .jobs = 3 } }");
    try expectConfig(.{ .test_step = "unit" }, ".{ .test_step = \"unit\" }");
    try expectConfig(.{ .check = .{ .run = &.{ .lint, .@"test" } } }, ".{ .check = .{ .run = .{ .lint, .@\"test\" } } }");
}

test "a lint section without rules keeps the default rules" {
    const parsed = try zon.parse(Config, testing.allocator, ".{ .lint = .{ .include = .{\"src\"} } }", .{});
    defer parsed.deinit();

    try testing.expectEqual(null, parsed.value.lint.rules);
}

test "a misspelled name is an error" {
    try testing.expectError(error.ParseZon, expectConfig(.{}, ".{ .mutat = .{} }"));
    try testing.expectError(error.ParseZon, expectConfig(.{}, ".{ .mutate = .{ .job = 3 } }"));
    try testing.expectError(error.ParseZon, expectConfig(.{}, ".{ .check = .{ .run = .{.lnt} } }"));
}

// `template` is written by hand, so this finds a setting that is out of date.
test "the template changes nothing, also with each default in use" {
    var source: std.ArrayList(u8) = .empty;
    defer source.deinit(testing.allocator);
    var lines = std.mem.splitScalar(u8, config.template, '\n');
    while (lines.next()) |line| {
        const text = std.mem.trimStart(u8, line, " ");
        const is_setting = std.mem.startsWith(u8, text, "// .") and std.mem.endsWith(u8, text, ",") and
            std.mem.find(u8, text, " = ") != null;
        try source.appendSlice(testing.allocator, if (is_setting) text["// ".len..] else line);
        try source.append(testing.allocator, '\n');
    }

    const expected: Config = .{ .lint = .{ .rules = lint.default_rules } };
    try expectConfig(expected, config.template);
    try expectConfig(expected, source.items);
}

test "writeTemplate makes a file and does not replace one" {
    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();
    const dir = tmp_dir.dir;

    try config.writeTemplate(testing.io, dir);
    var buffer: [4096]u8 = undefined;
    try testing.expectEqualStrings(config.template, try dir.readFile(testing.io, config.file_name, &buffer));
    try testing.expectError(error.PathAlreadyExists, config.writeTemplate(testing.io, dir));
}
