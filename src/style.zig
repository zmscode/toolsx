//! The colours of the text that `toolsx` writes. Colour is on when a stream is a
//! terminal. `NO_COLOR` turns it off. `CLICOLOR_FORCE` keeps it on when the output
//! goes to a pipe or a file. `zig` obeys the same two variables.

const std = @import("std");
const writeSafe = @import("stdx").Io.Terminal.writeSafe;
const Io = std.Io;
const Terminal = std.Io.Terminal;

/// What a piece of text is. Each role looks the same in all commands.
pub const Role = enum {
    /// The name of a part, such as one check of `toolsx check`.
    heading,
    /// A result that passed.
    success,
    /// The word `error`, and a result that failed.
    failure,
    /// The word `warning`, and a result that needs a look.
    warning,
    /// A file with its line, or a name.
    place,
    /// Text that is less important, such as the name of a rule.
    note,
};

/// The colour modes of the two output streams.
pub const Modes = struct {
    out: Terminal.Mode = .no_color,
    err: Terminal.Mode = .no_color,

    /// Looks at the two streams and at the environment.
    pub fn detect(
        /// The system interface.
        io: Io,
        /// The environment variables.
        environ: *const std.process.Environ.Map,
    ) Io.Cancelable!Modes {
        const off = isSet(environ, "NO_COLOR");
        const on = isSet(environ, "CLICOLOR_FORCE");

        return .{
            .out = try .detect(io, .stdout(), off, on),
            .err = try .detect(io, .stderr(), off, on),
        };
    }
};

fn isSet(environ: *const std.process.Environ.Map, name: []const u8) bool {
    const value = environ.get(name) orelse return false;

    return value.len > 0;
}

/// Writes `format` with the look of `role`.
pub fn print(
    /// Where the text goes, and its colour mode.
    terminal: Terminal,
    /// What the text is.
    role: Role,
    /// The format, as for `std.Io.Writer.print`.
    comptime format: []const u8,
    /// The values of the format.
    args: anytype,
) Terminal.SetColorError!void {
    switch (role) {
        .heading => {
            try terminal.setColor(.bold);
            try terminal.setColor(.cyan);
        },
        .success => try terminal.setColor(.green),
        .failure => {
            try terminal.setColor(.bold);
            try terminal.setColor(.red);
        },
        .warning => try terminal.setColor(.yellow),
        .place => try terminal.setColor(.bold),
        .note => try terminal.setColor(.dim),
    }
    try terminal.writer.print(format, args);
    try terminal.setColor(.reset);
}

/// Writes a path with the look of `.place`, then `suffix`, such as a line
/// number. A control character in the path becomes `?`, so that the name of a
/// file cannot control the terminal.
pub fn printPlace(
    /// Where the text goes, and its colour mode.
    terminal: Terminal,
    /// The path.
    path: []const u8,
    /// The format of the text after the path.
    comptime suffix: []const u8,
    /// The values of `suffix`.
    args: anytype,
) Terminal.SetColorError!void {
    try terminal.setColor(.bold);
    try writeSafe(terminal.writer, path);
    try terminal.writer.print(suffix, args);
    try terminal.setColor(.reset);
}

/// Writes the usage text of a command. A line that ends with `:` is a heading. The
/// first column of an indented line is a name. With colour off, the text does not
/// change.
pub fn printUsage(terminal: Terminal, text: []const u8) Terminal.SetColorError!void {
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        try printUsageLine(terminal, line);
        if (lines.peek() != null) try terminal.writer.writeByte('\n');
    }
}

fn printUsageLine(terminal: Terminal, line: []const u8) Terminal.SetColorError!void {
    if (std.mem.cutPrefix(u8, line, "Usage:")) |rest| {
        try print(terminal, .heading, "Usage:", .{});

        return terminal.writer.writeAll(rest);
    }
    if (std.mem.startsWith(u8, line, "  ")) {
        // The name ends where two spaces follow it.
        const end = std.mem.findPos(u8, line, 2, "  ") orelse line.len;
        try print(terminal, .place, "{s}", .{line[0..end]});

        return terminal.writer.writeAll(line[end..]);
    }
    if (std.mem.endsWith(u8, line, ":")) return print(terminal, .heading, "{s}", .{line});
    try terminal.writer.writeAll(line);
}

/// Writes `label` with the look of `role`, then `rest`, to `file`.
pub fn writeLabel(
    /// The system interface.
    io: Io,
    /// Standard output or standard error.
    file: Io.File,
    /// The colour mode of `file`.
    mode: Terminal.Mode,
    /// What `label` is.
    role: Role,
    /// The text that has the look.
    label: []const u8,
    /// The text after it, with its newline.
    rest: []const u8,
) !void {
    var buffer: [512]u8 = undefined;
    var writer = file.writerStreaming(io, &buffer);
    try print(.{ .writer = &writer.interface, .mode = mode }, role, "{s}", .{label});
    try writer.interface.writeAll(rest);
    try writer.interface.flush();
}

/// Writes a usage text to `file`.
pub fn writeUsage(io: Io, file: Io.File, mode: Terminal.Mode, text: []const u8) !void {
    var buffer: [1024]u8 = undefined;
    var writer = file.writerStreaming(io, &buffer);
    try printUsage(.{ .writer = &writer.interface, .mode = mode }, text);
    try writer.interface.flush();
}

test {
    _ = @import("tests/style_test.zig");
}
