//! What the terminal of the pages shows about this computer: the user, the branch,
//! the version of Zig, and the help text of the fish functions.

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;

/// The largest function file that is read.
const function_bytes_max = 256 * 1024;

/// The help text of one fish function.
pub const Function = struct {
    /// The name of the function.
    name: []const u8,
    /// Its `function` line and its `__help_` lines.
    lines: []const []const u8,
};

/// Returns the lines of a fish function file that tell how to use it: the line
/// that starts the function `name`, and each call of a `__help_` function. Returns
/// no line when the file does not start a function with that name.
///
/// Errors:
/// - `OutOfMemory`.
pub fn helpLines(
    /// Holds the returned list. The lines are parts of `text`.
    arena: std.mem.Allocator,
    /// The name of the function.
    name: []const u8,
    /// The text of the file.
    text: []const u8,
) ![]const []const u8 {
    var found: std.ArrayList([]const u8) = .empty;
    var starts = false;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |each| {
        const line = std.mem.trim(u8, each, " \t\r");
        if (std.mem.cutPrefix(u8, line, "function ")) |rest| {
            const end = std.mem.findScalar(u8, rest, ' ') orelse rest.len;
            if (!std.mem.eql(u8, rest[0..end], name)) continue;
            starts = true;
            try found.append(arena, line);
        } else if (std.mem.startsWith(u8, line, "__help_")) {
            try found.append(arena, line);
        }
    }

    return if (starts) found.items else &.{};
}

/// Returns the data of `/env.json`.
///
/// A part that cannot be read stays empty, because the pages work without it.
///
/// Errors:
/// - `OutOfMemory`.
pub fn json(
    /// Holds the returned text.
    arena: std.mem.Allocator,
    /// Reads the files.
    io: Io,
    /// Gives `USER` and `HOME`.
    environ: *const std.process.Environ.Map,
) ![]const u8 {
    return std.json.Stringify.valueAlloc(arena, .{
        .user = environ.get("USER") orelse "",
        .dir = environ.get("PWD") orelse "",
        .zig = builtin.zig_version_string,
        .branch = branch(arena, io),
        .functions = try functions(arena, io, environ.get("HOME")),
    }, .{});
}

/// The branch of the working directory, or `HEAD` when no branch is checked out.
fn branch(arena: std.mem.Allocator, io: Io) []const u8 {
    const head = Io.Dir.cwd().readFileAlloc(io, ".git/HEAD", arena, .limited(1024)) catch return "";
    const name = std.mem.cutPrefix(u8, head, "ref: refs/heads/") orelse return "HEAD";

    return std.mem.trimEnd(u8, name, "\n");
}

fn functions(arena: std.mem.Allocator, io: Io, home: ?[]const u8) ![]const Function {
    var found: std.ArrayList(Function) = .empty;
    const path = try std.fmt.allocPrint(arena, "{s}/.config/fish/functions", .{home orelse return &.{}});
    var dir = Io.Dir.cwd().openDir(io, path, .{ .iterate = true }) catch return &.{};
    defer dir.close(io);

    var entries = dir.iterate();
    while (entries.next(io) catch null) |entry| {
        const name = std.mem.cutSuffix(u8, entry.name, ".fish") orelse continue;
        // A name that starts with `_` is a helper, and the user does not type it.
        if (std.mem.startsWith(u8, name, "_")) continue;
        const text = dir.readFileAlloc(io, entry.name, arena, .limited(function_bytes_max)) catch
            continue;
        const lines = try helpLines(arena, name, text);
        if (lines.len == 0) continue;
        try found.append(arena, .{ .name = try arena.dupe(u8, name), .lines = lines });
    }

    return found.items;
}

test {
    _ = @import("tests/env_test.zig");
}
