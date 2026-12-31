//! The config file of `mutate`, such as `mutate.zon`. It uses `std.zon` only.

const std = @import("std");
const Allocator = std.mem.Allocator;

/// The settings that stay the same between runs. Zero means automatic.
pub const Config = struct {
    jobs: usize = 0,
    builds: usize = 0,
    /// In MB.
    memory: u64 = 0,
    optimize: enum { debug, safe } = .debug,
    one_per_line: bool = false,
};

/// The text of a new `mutate.zon`. Each setting is a comment with its default.
pub const default_zon =
    \\// The settings of `mutate`. Each setting shows its default.
    \\// To change one, remove its `//` and edit it. A flag overrides this file.
    \\.{
    \\    // Parallel processes. 0 uses one for each CPU.
    \\    // .jobs = 0,
    \\
    \\    // Parallel builds of single mutants. 0 uses half of the jobs.
    \\    // .builds = 0,
    \\
    \\    // Memory for all programs together, in MB. 0 uses half of the computer.
    \\    // .memory = 0,
    \\
    \\    // .debug or .safe. .safe gives faster tests and a slower build.
    \\    // .optimize = .debug,
    \\
    \\    // Run at most one mutant for each line.
    \\    // .one_per_line = false,
    \\}
    \\
;

/// Makes a config file with `default_zon`. It does not replace a file.
pub fn writeDefault(io: std.Io, dir: std.Io.Dir, path: []const u8) !void {
    var atomic = try dir.createFileAtomic(io, path, .{});
    defer atomic.deinit(io);

    try atomic.file.writeStreamingAll(io, default_zon);
    try atomic.file.sync(io);
    try atomic.link(io);
}

/// Parses the text of a config file. `diagnostics` says what is wrong with it.
/// Use an arena, which also owns the memory of `diagnostics`.
pub fn parse(
    arena: Allocator,
    source: [:0]const u8,
    diagnostics: *std.zon.parse.Diagnostics,
) error{ OutOfMemory, ParseZon }!Config {
    return std.zon.parse.fromSlice(Config, .{
        .gpa = arena,
        .arena = arena,
        .source = source,
        .diagnostics = diagnostics,
    });
}
