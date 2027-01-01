//! A test runner that runs no test. It writes the name of each test that the
//! compiler put in the program, and a zero byte after each name. A test name can
//! hold a newline, but not a zero byte.

const std = @import("std");
const builtin = @import("builtin");

/// `std.testing.fuzz` calls this through the root module. The runner runs no test,
/// so nothing calls it.
pub fn fuzz(
    /// The context of the fuzz test.
    context: anytype,
    /// The body of the fuzz test.
    comptime testOne: fn (@TypeOf(context), *std.testing.Smith) anyerror!void,
    /// The options of the fuzz test.
    options: std.testing.FuzzInputOptions,
) anyerror!void {
    _ = testOne;
    _ = options;
}

pub fn main() !void {
    const io = std.Io.Threaded.global_single_threaded.io();
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(io, &buffer);

    for (builtin.test_functions) |test_function| {
        try stdout.interface.print("{s}\x00", .{test_function.name});
    }
    try stdout.interface.flush();
}
