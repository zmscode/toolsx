//! What the terminal of the pages shows about this computer: the user, the branch,
//! and the version of Zig.

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;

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
    /// Gives `USER` and `PWD`.
    environ: *const std.process.Environ.Map,
) ![]const u8 {
    return std.json.Stringify.valueAlloc(arena, .{
        .user = environ.get("USER") orelse "",
        .dir = environ.get("PWD") orelse "",
        .zig = builtin.zig_version_string,
        .branch = branch(arena, io),
    }, .{});
}

/// The branch of the working directory, or `HEAD` when no branch is checked out.
fn branch(arena: std.mem.Allocator, io: Io) []const u8 {
    const head = Io.Dir.cwd().readFileAlloc(io, ".git/HEAD", arena, .limited(1024)) catch return "";
    const name = std.mem.cutPrefix(u8, head, "ref: refs/heads/") orelse return "HEAD";

    return std.mem.trimEnd(u8, name, "\n");
}
