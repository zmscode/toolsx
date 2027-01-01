//! `toolsx.zon`, the config file of a project. `.project` holds the facts that
//! more than one tool reads. `.tools` holds one section for each tool.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const zon = @import("stdx").zon;
const lint = @import("lint/lint.zig");
const mutate = @import("mutate/config.zig");
const docs = @import("docs/config.zig");
const bench = @import("bench/config.zig");
const callgraph = @import("callgraph/config.zig");
const trace = @import("trace/config.zig");
const project = @import("project.zig");

/// The name of the config file, in the directory of the project.
pub const file_name = "toolsx.zon";

/// The config files that `toolsx.zon` replaces.
const old_names = [_][]const u8{ "lint.zon", "mutate.zon" };

/// The name of each check of `toolsx check`.
pub const Check = enum { lint, tests, mutate, docs };

/// Who runs a tool: a person, or `toolsx check`.
pub const Caller = enum { standalone, check };

/// The settings of a tool when `check` runs it.
pub fn WhenRunByCheck(comptime Override: type) type {
    return union(enum) {
        /// The tool uses its section in `.tools`.
        same_as_standalone,
        /// The settings given here replace those of the section.
        override: Override,
    };
}

/// The `.project` section.
pub const Project = struct {
    /// The root file for `mutate` and `docs`. Null means that the tool finds it.
    root_source_file: ?[]const u8 = null,
    /// The `zig build` step that runs the tests.
    test_step_name: []const u8 = "test",
    /// Files and directories that no tool checks. `load` adds the directories of
    /// `project.skipped_directories`.
    excluded_paths: []const []const u8 = &.{},
};

/// The `.tools.check` section.
pub const CheckSettings = struct {
    /// The checks, in order. Empty means each one but `mutate`.
    tools_to_run_in_order: []const Check = &.{},
    /// The tools that can behave differently in `check`.
    settings_when_run_by_check: struct {
        lint: WhenRunByCheck(lint.Override) = .same_as_standalone,
        mutate: WhenRunByCheck(mutate.Override) = .same_as_standalone,
        docs: WhenRunByCheck(docs.Override) = .same_as_standalone,
    } = .{},
};

/// The whole file. A section that the file leaves out keeps its defaults.
pub const Config = struct {
    project: Project = .{},
    tools: struct {
        check: CheckSettings = .{},
        lint: lint.Config = .{},
        mutate: mutate.Config = .{},
        docs: docs.Config = .{},
        bench: bench.Config = .{},
        callgraph: callgraph.Config = .{},
        trace: trace.Config = .{},
    } = .{},

    /// The settings of `lint` for this caller.
    pub fn lintSettings(config: Config, caller: Caller) lint.Config {
        const by_check = config.tools.check.settings_when_run_by_check.lint;

        return resolve(config.tools.lint, by_check, caller);
    }

    /// The settings of `mutate` for this caller.
    pub fn mutateSettings(config: Config, caller: Caller) mutate.Config {
        const by_check = config.tools.check.settings_when_run_by_check.mutate;

        return resolve(config.tools.mutate, by_check, caller);
    }

    /// The settings of `docs` for this caller.
    pub fn docsSettings(
        /// The whole file.
        config: Config,
        /// Who runs the tool.
        caller: Caller,
    ) docs.Config {
        const by_check = config.tools.check.settings_when_run_by_check.docs;

        return resolve(config.tools.docs, by_check, caller);
    }
};

/// `section`, with the override of `check` on top when `check` is the caller.
fn resolve(section: anytype, by_check: anytype, caller: Caller) @TypeOf(section) {
    if (caller == .standalone or by_check == .same_as_standalone) return section;

    var result = section;
    const override = by_check.override;
    inline for (@typeInfo(@TypeOf(override)).@"struct".field_names) |name| {
        if (@field(override, name)) |value| @field(result, name) = value;
    }

    return result;
}

/// The text of a new `toolsx.zon`. The lint rules are not comments, because a rule
/// that is left out of `.rules` is `.allow`.
pub const template =
    \\// The settings of `toolsx`. A line with `//` shows a default.
    \\// To change it, remove the `//` and edit it.
    \\.{
    \\    // Facts that more than one tool reads.
    \\    .project = .{
    \\        // The root file for `mutate` and `docs`. null finds it.
    \\        // .root_source_file = null,
    \\        // The `zig build` step that runs the tests.
    \\        // .test_step_name = "test",
    \\        // Files and directories that no tool checks, such as "src/generated".
    \\        // No tool checks .zig-cache, zig-out, zig-pkg or vendor.
    \\        // .excluded_paths = .{},
    \\    },
    \\
    \\    .tools = .{
    \\        .check = .{
    \\            // The checks, in order. Empty means .lint and .tests. You can
    \\            // add .mutate and .docs.
    \\            // .tools_to_run_in_order = .{},
    \\
    \\            // How a tool behaves in `check`. `.same_as_standalone` uses its
    \\            // section below. `.{ .override = .{ ... } }` changes some settings.
    \\            .settings_when_run_by_check = .{
    \\                // .lint = .same_as_standalone,
    \\                // .mutate = .same_as_standalone,
    \\                // .docs = .same_as_standalone,
    \\            },
    \\        },
    \\
    \\        .lint = .{
    \\            // The paths to check. Empty means the `.paths` of build.zig.zon.
    \\            // .included_paths = .{},
    \\            // Check build.zig also, when a path does not name it.
    \\            // .lint_build_file = false,
    \\            // Its format is checked without this.
    \\            // .log_file_path = "zig-out/lint.log",
    \\
    \\            // .allow: not checked. .warn: reported. .reject: the check fails.
    \\            // .log: not printed, written to `log_file_path`.
    \\            // A rule that you remove from this list is .allow.
    \\            // One exception: `// lint:allow <rule>: <reason>` on the line or above.
    \\            .rules = .{
    \\                .formatting = .{ .level = .reject },
    \\                .long_functions = .{ .level = .reject, .line_count_max = 60 },
    \\                .abbreviations = .{ .level = .warn, .banned_names = .{ "arr", "tmp", "temp" } },
    \\                .debug_print = .{ .level = .reject },
    \\                .if_chains = .{ .level = .reject, .branch_count_max = 3 },
    \\                .switch_else = .{ .level = .reject },
    \\                .minmax_prefix = .{ .level = .warn },
    \\                .unbounded_loops = .{ .level = .allow },
    \\                .index_names = .{ .level = .allow },
    \\            },
    \\        },
    \\
    \\        .mutate = .{
    \\            // Empty means the `.paths` of build.zig.zon.
    \\            // .source_paths_to_mutate = .{},
    \\            // .work_directory_path = ".zig-cache/mutate",
    \\            // Only the lines that changed since a git ref, such as "main".
    \\            // .only_lines_changed_since_git_ref = null,
    \\            // .one_mutant_per_line_max = false,
    \\            // null uses one process for each CPU.
    \\            // .parallel_process_count = null,
    \\            // null uses half of the processes.
    \\            // .parallel_build_count = null,
    \\            // null uses half of the memory of the computer.
    \\            // .memory_megabytes_max = null,
    \\            // The most time for a build of the whole project. null means 600.
    \\            // .build_timeout_seconds = null,
    \\            // .debug or .safe. .safe gives faster tests and a slower build.
    \\            // .build_optimize_mode = .debug,
    \\            // The run fails below this share of caught mutants. null sets no limit.
    \\            // .caught_mutants_percent_min = null,
    \\        },
    \\
    \\        .bench = .{
    \\            // The measured runs of each benchmark. null runs until the mean
    \\            // is stable.
    \\            // .runs = null,
    \\            // .warmup_runs = 0,
    \\            // Run the benchmarks in turns, not one after the other.
    \\            // .alternate_runs = true,
    \\            // null sets no limit.
    \\            // .timeout_seconds = null,
    \\            // The command that makes the programs.
    \\            // .build_command = .{ "zig", "build" },
    \\            // The file with one line for each run. null writes none.
    \\            // .history_path = ".zig-cache/toolsx/bench/history.jsonl",
    \\            // Each one is a name and the words of a command, such as
    \\            //     .{ .name = "help", .argv = .{ "zig", "help" } },
    \\            // .benchmarks = .{},
    \\        },
    \\
    \\        .callgraph = .{
    \\            // The compiler with `zig.patch`, which writes AIR. null means none.
    \\            // .compiler_path = null,
    \\            // Functions that `--unused` must not list, such as "src/a.zig:run".
    \\            // .extra_roots = .{},
    \\            // Functions that are recursive on purpose.
    \\            // .allowed_cycles = .{},
    \\        },
    \\
    \\        .trace = .{
    \\            // .text is the report for a person. .json and .zon hold each
    \\            // total, for a program. `--format` replaces this.
    \\            // .output_format = .text,
    \\        },
    \\
    \\        .docs = .{
    \\            // 0 selects a free port.
    \\            // .server_port = 47180,
    \\            // .open_in_browser_after_start = true,
    \\        
    \\            // The rules of `toolsx docs --check`. A rule that you remove from
    \\            // this list is .allow. One exception:
    \\            // `// docs:allow <rule>: <reason>` on the line or above.
    \\            .rules = .{
    \\                .module_comment = .reject,
    \\                .declarations = .reject,
    \\                .members = .warn,
    \\                .parameters = .warn,
    \\                .private_globals = .allow,
    \\                .examples = .allow,
    \\            },
    \\        },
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
        if (err == error.FileNotFound and path == null) return withSkipped(arena, .{});
        if (err == error.ParseZon) std.process.fatal("{s}", .{errors.written()});
        std.process.fatal("cannot read {s}: {t}", .{ name, err });
    };

    return withSkipped(arena, parsed.value);
}

/// `config`, with the directories that no tool checks added to its own list.
fn withSkipped(arena: Allocator, config: Config) Allocator.Error!Config {
    var result = config;
    const lists: []const []const []const u8 = &.{ &project.skipped_directories, config.project.excluded_paths };
    result.project.excluded_paths = try std.mem.concat(arena, []const u8, lists);

    return result;
}

/// Without this, the settings of an old file stop to apply with no message.
fn refuseOldFiles(io: Io, dir: Io.Dir) !void {
    for (old_names) |name| {
        _ = dir.statFile(io, name, .{}) catch |err| {
            if (err == error.FileNotFound) continue;

            return err;
        };
        std.process.fatal(
            "{s} is not read. Move its settings to .tools.{s} in {s}, then delete it.",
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
