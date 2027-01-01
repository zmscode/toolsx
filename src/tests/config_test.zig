const std = @import("std");
const testing = std.testing;
const zon = @import("stdx").zon;
const config = @import("../config.zig");
const lint = @import("../lint/lint.zig");
const docs = @import("../docs/config.zig");

const Config = config.Config;

fn expectConfig(expected: Config, source: []const u8) !void {
    const parsed = try zon.parse(Config, testing.allocator, source, .{});
    defer parsed.deinit();

    try testing.expectEqualDeep(expected, parsed.value);
}

test "a setting that the file leaves out keeps its default" {
    try expectConfig(.{ .project = .{ .test_step_name = "unit" } }, ".{ .project = .{ .test_step_name = \"unit\" } }");
    try expectConfig(
        .{ .tools = .{ .mutate = .{ .parallel_process_count = 3 } } },
        ".{ .tools = .{ .mutate = .{ .parallel_process_count = 3 } } }",
    );
    try expectConfig(
        .{ .tools = .{ .check = .{ .tools_to_run_in_order = &.{ .lint, .mutate } } } },
        ".{ .tools = .{ .check = .{ .tools_to_run_in_order = .{ .lint, .mutate } } } }",
    );
}

test "the output of trace can be JSON or ZON" {
    try expectConfig(
        .{ .tools = .{ .trace = .{ .output_format = .zon } } },
        ".{ .tools = .{ .trace = .{ .output_format = .zon } } }",
    );
    try expectConfig(
        .{ .tools = .{ .trace = .{ .output_format = .json } } },
        ".{ .tools = .{ .trace = .{ .output_format = .json } } }",
    );
}

test "check changes only the settings that its override gives" {
    const source =
        \\.{ .tools = .{
        \\    .check = .{ .settings_when_run_by_check = .{
        \\        .mutate = .{ .override = .{ .parallel_process_count = 2 } },
        \\    } },
        \\    .mutate = .{ .parallel_process_count = 8, .memory_megabytes_max = 100 },
        \\} }
    ;
    const parsed = try zon.parse(Config, testing.allocator, source, .{});
    defer parsed.deinit();

    const alone = parsed.value.mutateSettings(.standalone);
    const checked = parsed.value.mutateSettings(.check);

    try testing.expectEqual(8, alone.parallel_process_count);
    try testing.expectEqual(2, checked.parallel_process_count);
    try testing.expectEqual(100, checked.memory_megabytes_max);
}

test "a tool that is the same as standalone keeps its section in check" {
    const source = ".{ .tools = .{ .lint = .{ .included_paths = .{\"src\"} } } }";
    const parsed = try zon.parse(Config, testing.allocator, source, .{});
    defer parsed.deinit();

    try testing.expectEqualDeep(parsed.value.lintSettings(.standalone), parsed.value.lintSettings(.check));
    try testing.expectEqual(null, parsed.value.tools.lint.rules);
}

test "a misspelled or unbuilt name is an error" {
    try testing.expectError(error.ParseZon, expectConfig(.{}, ".{ .tool = .{} }"));
    try testing.expectError(error.ParseZon, expectConfig(.{}, ".{ .tools = .{ .profile = .{} } }"));
    try testing.expectError(error.ParseZon, expectConfig(.{}, ".{ .tools = .{ .mutate = .{ .jobs = 3 } } }"));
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

    const expected: Config = .{ .tools = .{
        .lint = .{ .rules = lint.default_rules },
        .docs = .{ .rules = docs.default_rules },
    } };
    try expectConfig(expected, config.template);
    try expectConfig(expected, source.items);
}

test "writeTemplate makes a file and does not replace one" {
    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();
    const dir = tmp_dir.dir;

    try config.writeTemplate(testing.io, dir);
    var buffer: [8192]u8 = undefined;
    try testing.expectEqualStrings(config.template, try dir.readFile(testing.io, config.file_name, &buffer));
    try testing.expectError(error.PathAlreadyExists, config.writeTemplate(testing.io, dir));
}

test "load adds the fixed directories to the excluded paths" {
    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();
    const dir = tmp_dir.dir;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const source = ".{ .project = .{ .excluded_paths = .{\"generated\"} } }";
    try dir.writeFile(testing.io, .{ .sub_path = config.file_name, .data = source });

    const loaded = try config.load(arena.allocator(), testing.io, dir, null);

    const excluded = loaded.project.excluded_paths;
    try testing.expectEqualStrings(".zig-cache", excluded[0]);
    try testing.expectEqualStrings("generated", excluded[excluded.len - 1]);
}
