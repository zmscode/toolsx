//! `toolsx.zon`, the config file of a project. Each tool has its own section.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const zon = @import("stdx").zon;
const lint = @import("lint/lint.zig");
const mutate = @import("mutate/config.zig");

/// The name of the config file, in the directory of the project.
pub const file_name = "toolsx.zon";

/// The config files that `toolsx.zon` replaces.
const old_names = [_][]const u8{ "lint.zon", "mutate.zon" };

/// The name of each check of `toolsx check`.
pub const Check = enum { @"fmt-check", lint, @"test", @"unrun-tests" };

/// The whole file. A section that the file leaves out keeps its defaults.
pub const Config = struct {
    /// The `zig build` step that runs the tests. More than one tool uses it.
    test_step: []const u8 = "test",
    /// The settings of `toolsx check`.
    check: struct {
        /// The checks, in order. Empty means all of them.
        run: []const Check = &.{},
    } = .{},
    /// The settings of `toolsx lint`.
    lint: lint.Config = .{},
    /// The settings of `toolsx mutate`.
    mutate: mutate.Config = .{},
};

/// The text of a new `toolsx.zon`. The lint rules are not comments, because a rule
/// that is left out of `.rules` is `.allow`.
pub const template =
    \\// The settings of `toolsx`. A line with `//` shows a default.
    \\// To change it, remove the `//` and edit it.
    \\.{
    \\    // The `zig build` step that runs the tests.
    \\    // .test_step = "test",
    \\
    \\    .check = .{
    \\        // The checks of `toolsx check`, in order. Empty means all of them:
    \\        // .@"fmt-check", .lint, .@"test" and .@"unrun-tests".
    \\        // .run = .{},
    \\    },
    \\
    \\    .lint = .{
    \\        // The paths to check. Empty means the `.paths` of build.zig.zon.
    \\        // .include = .{},
    \\        // .exclude = .{ ".zig-cache", "zig-out", "zig-pkg", "vendor" },
    \\        // .log_path = "zig-out/lint.log",
    \\
    \\        // .allow: not checked. .warn: reported. .reject: reported, and the check fails.
    \\        // .log: not printed, written to `log_path`.
    \\        // A rule that you remove from this list is .allow.
    \\        // One exception: `// lint:allow <rule>: <reason>` on the line or the line above.
    \\        .rules = .{
    \\            .long_functions = .{ .level = .reject, .lines_max = 60 },
    \\            .abbreviations = .{ .level = .warn, .banned = .{ "arr", "tmp", "temp" } },
    \\            .debug_print = .{ .level = .reject },
    \\            .if_chains = .{ .level = .reject, .branches_max = 3 },
    \\            .switch_else = .{ .level = .reject },
    \\            .minmax_prefix = .{ .level = .warn },
    \\            .unbounded_loops = .{ .level = .allow },
    \\            .index_names = .{ .level = .allow },
    \\        },
    \\    },
    \\
    \\    .mutate = .{
    \\        // Parallel processes. 0 uses one for each CPU.
    \\        // .jobs = 0,
    \\        // Parallel builds of single mutants. 0 uses half of the jobs.
    \\        // .builds = 0,
    \\        // Memory for all programs together, in MB. 0 uses half of the computer.
    \\        // .memory = 0,
    \\        // .debug or .safe. .safe gives faster tests and a slower build.
    \\        // .optimize = .debug,
    \\        // Run at most one mutant for each line.
    \\        // .one_per_line = false,
    \\    },
    \\}
    \\
;

/// Reads the config of a project.
///
/// Without `path`, it reads `toolsx.zon` in `dir`, and returns the defaults when
/// there is none. It stops the program with a message when the file is wrong, when
/// a file of `path` is absent, or when `dir` has an old config file.
pub fn load(
    /// Owns the memory of the result.
    arena: Allocator,
    /// Reads the file.
    io: Io,
    /// The directory of the project.
    dir: Io.Dir,
    /// A file to read in place of `toolsx.zon`, relative to `dir`.
    path: ?[]const u8,
) !Config {
    if (path == null) try refuseOldFiles(io, dir);

    var errors: Io.Writer.Allocating = .init(arena);
    const options: zon.ReadOptions = .{ .errors = &errors.writer };
    const name = path orelse file_name;
    // The result lives as long as `arena`, so it is not freed here.
    const parsed = zon.read(Config, arena, io, dir, name, options) catch |err| {
        if (err == error.FileNotFound and path == null) return .{};
        if (err == error.ParseZon) std.process.fatal("{s}", .{errors.written()});
        std.process.fatal("cannot read {s}: {t}", .{ name, err });
    };

    return parsed.value;
}

/// Without this, the settings of an old file stop to apply with no message.
fn refuseOldFiles(io: Io, dir: Io.Dir) !void {
    for (old_names) |name| {
        _ = dir.statFile(io, name, .{}) catch |err| {
            if (err == error.FileNotFound) continue;

            return err;
        };
        std.process.fatal(
            "{s} is not read. Move its settings to the .{s} section of {s}, then delete it.",
            .{ name, std.fs.path.stem(name), file_name },
        );
    }
}

/// Makes `toolsx.zon` in `dir` with `template`. It does not replace a file.
pub fn writeTemplate(io: Io, dir: Io.Dir) !void {
    try zon.writeTemplate(io, dir, file_name, template);
}

test {
    _ = @import("tests/config_test.zig");
}
