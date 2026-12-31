//! The `.bench` section of `toolsx.zon`.

/// One benchmark of the file.
pub const Benchmark = struct {
    /// The name in the report.
    name: []const u8,
    /// The program and its arguments. No shell reads them.
    argv: []const []const u8,
};

/// The settings of `toolsx bench`.
pub const Config = struct {
    /// The measured runs of each benchmark. Null means 10.
    runs: ?u32 = null,
    /// The runs of each benchmark before the measured runs.
    warmup_runs: u32 = 0,
    /// Run the benchmarks in turns, not one after the other.
    alternate_runs: bool = true,
    /// A run that takes longer is stopped. Null sets no limit.
    timeout_seconds: ?u32 = null,
    /// The benchmarks that run when the command line gives none.
    benchmarks: []const Benchmark = &.{},
};
