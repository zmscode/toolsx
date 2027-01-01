//! `toolsx callgraph --setup`: builds the patched compiler, checks that
//! `callgraph` can read it, and keeps it in the cache of the user.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const Map = std.process.Environ.Map;
const stdx = @import("stdx");

const patch = @embedFile("zig.patch");
const script = @embedFile("build-compiler.sh");
/// A small project with one of each kind of call, and its graph.
const check_build = @embedFile("check/build.zig.in");
const check_main = @embedFile("check/main.zig.in");
const check_expected = @embedFile("check/expected.dot");

/// The longest time of the download and the build, which take minutes.
const build_seconds_max = 60 * 60;
/// The longest time of the run that checks a compiler, which takes seconds.
const check_seconds_max = 10 * 60;

/// The directory of the compiler in the cache. Its name has the Zig version and a
/// sum of the patch, so a new patch gives a new compiler. Null when neither
/// variable gives a place.
pub fn directory(
    /// An arena, because the function frees nothing.
    arena: Allocator,
    /// `XDG_CACHE_HOME`.
    cache_home: ?[]const u8,
    /// `HOME`.
    home: ?[]const u8,
    /// The version of the compiler of the project.
    version: []const u8,
) Allocator.Error!?[]const u8 {
    const name = try std.fmt.allocPrint(arena, "{s}-{x:0>8}", .{ version, std.hash.Crc32.hash(patch) });
    // A relative `XDG_CACHE_HOME` does not count.
    if (cache_home) |path| {
        if (std.fs.path.isAbsolute(path)) return try std.fs.path.join(arena, &.{ path, "toolsx", "zig-air", name });
    }
    const path = home orelse return null;
    if (path.len == 0) return null;

    return try std.fs.path.join(arena, &.{ path, ".cache", "toolsx", "zig-air", name });
}

/// The compiler that `setup` made for the compiler of the project, or null.
pub fn installed(
    /// An arena, because the function frees nothing.
    arena: Allocator,
    /// The system interface.
    io: Io,
    /// Gives the place of the cache.
    environ_map: *const Map,
    /// The compiler of the project.
    zig: []const u8,
) !?[]const u8 {
    const found = try cacheDirectory(arena, io, environ_map, zig) orelse return null;
    const compiler = try std.fs.path.join(arena, &.{ found, "zig" });
    Io.Dir.accessAbsolute(io, compiler, .{}) catch return null;

    return compiler;
}

fn cacheDirectory(arena: Allocator, io: Io, environ_map: *const Map, zig: []const u8) !?[]const u8 {
    const result = std.process.run(arena, io, .{ .argv = &.{ zig, "version" } }) catch return null;
    const version = std.mem.trim(u8, result.stdout, " \r\n");
    if (version.len == 0) return null;

    return directory(arena, environ_map.get("XDG_CACHE_HOME"), environ_map.get("HOME"), version);
}

/// Builds the compiler, unless the cache has one that passes the check. A
/// compiler that fails the check is not kept. Returns the exit code.
pub fn run(
    /// An arena, because the function frees nothing.
    arena: Allocator,
    /// The system interface.
    io: Io,
    /// The environment of the build, and the place of the cache.
    environ_map: *const Map,
    /// The compiler of the project.
    zig: []const u8,
) !u8 {
    const found = try cacheDirectory(arena, io, environ_map, zig) orelse {
        std.log.err("cannot find the cache directory. Check `{s} version` and HOME", .{zig});

        return 1;
    };
    try Io.Dir.cwd().createDirPath(io, found);
    var place = try Io.Dir.openDirAbsolute(io, found, .{});
    defer place.close(io);
    const compiler = try std.fs.path.join(arena, &.{ found, "zig" });
    if (place.access(io, "zig", .{})) |_| {
        if (try passes(arena, io, zig, found, compiler)) return ready(compiler);
    } else |_| {}

    try place.writeFile(io, .{ .sub_path = "zig.patch", .data = patch });
    try place.writeFile(io, .{ .sub_path = "build-compiler.sh", .data = script });
    const built = try build(arena, io, environ_map, zig, found) orelse return 1;
    if (!try passes(arena, io, zig, found, built)) {
        std.log.err("callgraph cannot read the new compiler, so it is not used. It is at {s}", .{built});

        return 1;
    }
    try place.rename("new/zig", place, "zig", io);
    try place.deleteTree(io, "new");

    return ready(compiler);
}

fn ready(compiler: []const u8) u8 {
    std.log.info("callgraph is ready. The compiler is {s}", .{compiler});

    return 0;
}

/// Runs the build script. Returns the path of the new compiler, or null after the
/// errors of the script.
fn build(
    arena: Allocator,
    io: Io,
    environ_map: *const Map,
    zig: []const u8,
    found: []const u8,
) !?[]const u8 {
    var variables = try environ_map.clone(arena);
    try variables.put("ZIG", zig);
    // The script then does not say how to set the variable.
    try variables.put("TOOLSX_SETUP", "1");
    const script_path = try std.fs.path.join(arena, &.{ found, "build-compiler.sh" });
    const output = try std.fs.path.join(arena, &.{ found, "new" });
    const result = try stdx.os.run(arena, io, &.{ "sh", script_path, output }, .{
        .environ_map = &variables,
        .stdout = .ignore,
        .stderr = .inherit,
        .timeout = .fromSeconds(build_seconds_max),
    });
    if (result.status == .timed_out) std.log.err("the build ran for more than {d} s", .{build_seconds_max});
    if (!result.ok()) return null;

    return try std.fs.path.join(arena, &.{ output, "zig" });
}

/// True when `callgraph` with `compiler` gives the expected graph of the check
/// project. Writes why not.
fn passes(arena: Allocator, io: Io, zig: []const u8, found: []const u8, compiler: []const u8) !bool {
    const project = try std.fs.path.join(arena, &.{ found, "check" });
    try Io.Dir.cwd().createDirPath(io, try std.fs.path.join(arena, &.{ project, "src" }));
    var place = try Io.Dir.openDirAbsolute(io, project, .{});
    defer place.close(io);
    try place.writeFile(io, .{ .sub_path = "build.zig", .data = check_build });
    try place.writeFile(io, .{ .sub_path = "src/main.zig", .data = check_main });

    const self = try std.process.executablePathAlloc(io, arena);
    const argv: []const []const u8 = &.{
        self,
        try std.fmt.allocPrint(arena, "--zig={s}", .{zig}),
        "callgraph",
        try std.fmt.allocPrint(arena, "--compiler={s}", .{compiler}),
        "--format=dot",
    };
    const result = try stdx.os.run(arena, io, argv, .{ .cwd = project, .timeout = .fromSeconds(check_seconds_max) });
    if (result.ok() and std.mem.eql(u8, result.stdout, check_expected)) return true;
    try Io.File.stderr().writeStreamingAll(io, result.stderr);
    std.log.warn("the check of {s} did not give the expected graph", .{compiler});

    return false;
}

test {
    _ = @import("tests/setup_test.zig");
}
