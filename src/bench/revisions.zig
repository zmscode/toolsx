//! The files of an earlier commit, for `--since` and `--pick`. It changes no
//! branch, worktree or jj workspace.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const stdx = @import("stdx");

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

/// The line of a commit in the list of `--pick`.
pub fn pickLabel(arena: Allocator, commit: stdx.vcs.Commit) ![]const u8 {
    const day = @divFloor(commit.time.nanoseconds, std.time.ns_per_day);
    const date = try stdx.time.Date.fromEpochDay(@intCast(day));
    const id = commit.change_id orelse commit.short_id;

    return std.fmt.allocPrint(arena, "{s}  {f}  {s}", .{ id, date, commit.subject });
}

/// Shows the newest commits, and returns the id of the one that the user selects.
pub fn pick(arena: Allocator, io: Io) ![]const u8 {
    const repository = try Repository.open(arena, io, ".");
    const commits = try repository.log(arena, io, pick_count);
    const labels = try arena.alloc([]const u8, commits.len);
    for (labels, commits) |*label, commit| label.* = try pickLabel(arena, commit);

    const number = stdx.Io.select(io, "Compare with", labels, .{ .rows = pick_count }) catch |err| {
        switch (err) {
            error.NotATerminal => std.log.err("--pick needs a terminal. Give --since=<revision>.", .{}),
            error.Interrupted, error.EndOfInput => std.log.err("no commit was selected", .{}),
            // lint:allow switch_else: each other error goes to the caller.
            else => return err,
        }

        return error.Reported;
    };

    return commits[number].id;
}
