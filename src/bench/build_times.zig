//! `--build`: the time of a build with an empty local cache, the time of a build
//! with no change, and the size of the installed programs.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const stdx = @import("stdx");
const log = @import("log.zig");

/// The cache and the output of the measured builds. The cache of the user stays.
const work_directory = ".zig-cache/toolsx/bench/build";

/// Runs a build command in `directory`, and returns its time. The output of a
/// build that fails goes to standard error.
pub fn run(
    gpa: Allocator,
    io: Io,
    argv: []const []const u8,
    /// Null is the current directory.
    directory: ?[]const u8,
) !u64 {
    var result = try stdx.os.run(gpa, io, argv, .{ .cwd = directory, .stop_children = true });
    defer result.deinit(gpa);
    if (result.ok()) return @intCast(@max(result.duration.nanoseconds, 0));
    try Io.File.stderr().writeStreamingAll(io, result.stdout);
    try Io.File.stderr().writeStreamingAll(io, result.stderr);
    std.log.err("the build command failed", .{});

    return error.Reported;
}

/// Measures the builds of `command`, which must be a `zig build` command.
pub fn measure(
    /// Owns the result.
    arena: Allocator,
    gpa: Allocator,
    io: Io,
    command: []const []const u8,
) !log.Build {
    const cwd = Io.Dir.cwd();
    try cwd.deleteTree(io, work_directory);
    try cwd.createDirPath(io, work_directory);
    const extra: []const []const u8 = &.{
        "--cache-dir", work_directory ++ "/cache",
        "-p",          work_directory ++ "/out",
    };
    const argv = try std.mem.concat(arena, []const u8, &.{ command, extra });
    const cold_ns = try run(gpa, io, argv, null);
    const warm_ns = try run(gpa, io, argv, null);

    const Program = @typeInfo(@FieldType(log.Build, "programs")).pointer.child;
    var programs: std.ArrayList(Program) = .empty;
    var binaries = cwd.openDir(io, work_directory ++ "/out/bin", .{ .iterate = true }) catch |err| {
        if (err != error.FileNotFound) return err;

        return .{ .cold_ns = cold_ns, .warm_ns = warm_ns, .programs = &.{} };
    };
    defer binaries.close(io);
    var entries = binaries.iterate();
    while (try entries.next(io)) |entry| {
        if (entry.kind != .file) continue;
        const stat = try binaries.statFile(io, entry.name, .{});
        try programs.append(arena, .{ .name = try arena.dupe(u8, entry.name), .bytes = stat.size });
    }

    return .{ .cold_ns = cold_ns, .warm_ns = warm_ns, .programs = programs.items };
}
