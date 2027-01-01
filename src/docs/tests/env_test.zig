const std = @import("std");
const env = @import("../env.zig");

test "helpLines keeps the function line and the help calls" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    const lines = try env.helpLines(arena.allocator(), "close",
        \\function close --description 'Kill a port'
        \\    __help_sec USAGE
        \\    kill $pids
        \\end
    );

    try std.testing.expectEqual(2, lines.len);
    try std.testing.expectEqualStrings("__help_sec USAGE", lines[1]);
}

test "helpLines returns nothing for a file without the function" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    const lines = try env.helpLines(arena.allocator(), "close", "__help_sec USAGE\n");

    try std.testing.expectEqual(0, lines.len);
}
