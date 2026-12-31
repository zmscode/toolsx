const std = @import("std");
const testing = std.testing;
const style = @import("../style.zig");

fn painted(mode: std.Io.Terminal.Mode, text: []const u8, out: *std.Io.Writer.Allocating) ![]const u8 {
    try style.printUsage(.{ .writer = &out.writer, .mode = mode }, text);

    return out.written();
}

test "writes plain text with colour off, and colour codes with colour on" {
    var plain: std.Io.Writer.Allocating = .init(testing.allocator);
    defer plain.deinit();
    try style.print(.{ .writer = &plain.writer, .mode = .no_color }, .failure, "error: {d}", .{7});
    try testing.expectEqualStrings("error: 7", plain.written());

    var coloured: std.Io.Writer.Allocating = .init(testing.allocator);
    defer coloured.deinit();
    try style.print(.{ .writer = &coloured.writer, .mode = .escape_codes }, .success, "ok", .{});
    try testing.expectEqualStrings("\x1b[32mok\x1b[0m", coloured.written());
}

test "colours the headings and names of a usage text, and keeps its words" {
    const text = "usage: x <command>\n\ncommands:\n  check [name]   run them\n";

    var plain: std.Io.Writer.Allocating = .init(testing.allocator);
    defer plain.deinit();
    try testing.expectEqualStrings(text, try painted(.no_color, text, &plain));

    var coloured: std.Io.Writer.Allocating = .init(testing.allocator);
    defer coloured.deinit();
    const out = try painted(.escape_codes, text, &coloured);
    try testing.expect(std.mem.find(u8, out, "\x1b[1m\x1b[36mcommands:\x1b[0m\n") != null);
    try testing.expect(std.mem.find(u8, out, "\x1b[1m  check [name]\x1b[0m   run them\n") != null);
}

test "NO_COLOR turns colour off, also when CLICOLOR_FORCE is set" {
    var environ: std.process.Environ.Map = .init(testing.allocator);
    defer environ.deinit();

    try environ.put("CLICOLOR_FORCE", "1");
    const forced = try style.Modes.detect(testing.io, &environ);
    try testing.expect(forced.out == .escape_codes and forced.err == .escape_codes);

    try environ.put("NO_COLOR", "1");
    const off = try style.Modes.detect(testing.io, &environ);
    try testing.expect(off.out == .no_color and off.err == .no_color);
}
