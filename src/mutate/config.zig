//! The `.mutate` section of `toolsx.zon`.

/// The settings that stay the same between runs. Null means that the tool chooses.
pub const Config = struct {
    /// The paths with the code to mutate. Empty means the `.paths` of the project.
    source_paths_to_mutate: []const []const u8 = &.{},
    /// Where the tool keeps its work files.
    work_directory_path: []const u8 = ".zig-cache/mutate",
    /// Only mutants on lines that changed since this git ref.
    only_lines_changed_since_git_ref: ?[]const u8 = null,
    /// Run at most one mutant for each line.
    one_mutant_per_line_max: bool = false,
    /// Null uses one process for each CPU.
    parallel_process_count: ?usize = null,
    /// Parallel builds of single mutants. Null uses half of the processes.
    parallel_build_count: ?usize = null,
    /// Memory for all programs together. Null uses half of the computer.
    memory_megabytes_max: ?u64 = null,
    /// The most time for a build of the whole project. Null means 600 s.
    build_timeout_seconds: ?u64 = null,
    /// `.safe` gives faster tests and a slower build.
    build_optimize_mode: enum { debug, safe } = .debug,
    /// The run fails when tests catch a lower share of the mutants that they reach,
    /// from 0 to 100. Null sets no limit.
    caught_mutants_percent_min: ?u8 = null,
};

/// The settings that `check` can change. Null keeps the value of `.mutate`. To
/// go back to the choice of the tool, give 0 for a number and "" for a git ref.
pub const Override = struct {
    source_paths_to_mutate: ?[]const []const u8 = null,
    work_directory_path: ?[]const u8 = null,
    only_lines_changed_since_git_ref: ?[]const u8 = null,
    one_mutant_per_line_max: ?bool = null,
    parallel_process_count: ?usize = null,
    parallel_build_count: ?usize = null,
    memory_megabytes_max: ?u64 = null,
    build_timeout_seconds: ?u64 = null,
    build_optimize_mode: ?@FieldType(Config, "build_optimize_mode") = null,
    caught_mutants_percent_min: ?u8 = null,
};
