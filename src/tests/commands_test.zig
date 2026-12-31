const std = @import("std");
const testing = std.testing;
const commands = @import("../commands.zig");

test "splitAtDashes gives the arguments of zig build after --" {
    const split = commands.splitAtDashes(&.{ "lint", "--", "-Dfast" });

    try testing.expectEqual(1, split.own.len);
    try testing.expectEqualStrings("-Dfast", split.build[0]);
}

test "splitAtDashes keeps all arguments without --" {
    const split = commands.splitAtDashes(&.{"lint"});

    try testing.expectEqual(1, split.own.len);
    try testing.expectEqual(0, split.build.len);
}
