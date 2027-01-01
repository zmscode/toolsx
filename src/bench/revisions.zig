//! The files of an earlier commit, for `--since` and `--pick`. It changes no
//! branch, worktree or jj workspace.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const stdx = @import("stdx");
const style = @import("../style.zig");

const Repository = stdx.vcs.Repository;

/// Where the copies go.
const trees_directory = ".zig-cache/toolsx/bench/trees";
/// The number of commits that `--pick` shows.
const pick_count = 20;

/// A copy of the files of a commit.
pub const Tree = struct {
    commit: stdx.vcs.Commit,
    /// The directory of the copy, from the current directory.
    path: []const u8,
};

/// The id of the commit of the files, or null without version control. For jj,
/// it is the commit of the working copy.
pub fn current(arena: Allocator, io: Io) ?[]const u8 {
    // A log with no commit is still a log, so each failure gives null.
    const repository = Repository.open(arena, io, ".") catch return null;
    const revision = if (repository.kind == .jj) "@" else "HEAD";
    const commit = repository.resolve(arena, io, revision) catch return null;

    return commit.id;
}

/// Copies the files of `revision`. A copy of the same commit stays and is used
/// again.
pub fn checkout(arena: Allocator, io: Io, revision: []const u8) !Tree {
    const repository = Repository.open(arena, io, ".") catch |err| {
        if (err != error.NotARepository) return err;
        std.log.err("there is no git or jj repository here", .{});

        return error.Reported;
    };
    const commit = repository.resolve(arena, io, revision) catch |err| {
        if (err != error.UnknownRevision and err != error.AmbiguousRevision) return err;
        std.log.err("{s} is not one commit", .{revision});

        return error.Reported;
    };
    const path = try std.fmt.allocPrint(arena, "{s}/{s}", .{ trees_directory, commit.id });
    const marker = try std.fmt.allocPrint(arena, "{s}.complete", .{path});
    const cwd = Io.Dir.cwd();
    cwd.access(io, marker, .{}) catch {
        // A copy that stopped in the middle starts again.
        try cwd.deleteTree(io, path);
        try repository.copyFiles(arena, io, commit.id, path);
        try cwd.writeFile(io, .{ .sub_path = marker, .data = "" });
    };

    return .{ .commit = commit, .path = path };
}

/// Shows the newest commits, and returns the id of the one that the user selects.
pub fn pick(arena: Allocator, io: Io, mode: Io.Terminal.Mode) ![]const u8 {
    if (!try Io.File.stdin().isTty(io)) {
        std.log.err("--pick needs a terminal. Give --since=<revision>.", .{});

        return error.Reported;
    }
    const repository = try Repository.open(arena, io, ".");
    const commits = try repository.log(arena, io, pick_count);
    var out_buffer: [4096]u8 = undefined;
    var stderr = Io.File.stderr().writerStreaming(io, &out_buffer);
    const terminal: Io.Terminal = .{ .writer = &stderr.interface, .mode = mode };
    for (commits, 1..) |commit, number| {
        try stderr.interface.print("{d: >3}  ", .{number});
        try style.print(terminal, .place, "{s}", .{commit.change_id orelse commit.short_id});
        try stderr.interface.writeAll("  ");
        const seconds: u64 = @intCast(@max(@divFloor(commit.time.nanoseconds, std.time.ns_per_s), 0));
        const day = (std.time.epoch.EpochSeconds{ .secs = seconds }).getEpochDay().calculateYearDay();
        const month = day.calculateMonthDay();
        try style.print(terminal, .note, "{d}-{d:0>2}-{d:0>2}", .{ day.year, month.month.numeric(), month.day_index + 1 });
        try stderr.interface.print("  {s}\n", .{commit.subject});
    }
    try stderr.interface.writeAll("number of the commit to compare with: ");
    try stderr.interface.flush();

    var in_buffer: [128]u8 = undefined;
    var stdin = Io.File.stdin().readerStreaming(io, &in_buffer);
    const line = try stdin.interface.takeDelimiter('\n') orelse "";
    const number = std.fmt.parseInt(usize, std.mem.trim(u8, line, " \r\t"), 10) catch 0;
    if (number == 0 or number > commits.len) {
        std.log.err("give a number from 1 to {d}", .{commits.len});

        return error.Reported;
    }

    return commits[number - 1].id;
}
