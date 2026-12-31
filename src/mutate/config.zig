//! The `.mutate` section of `toolsx.zon`.

/// The settings that stay the same between runs. Zero means automatic.
pub const Config = struct {
    /// Parallel processes.
    jobs: usize = 0,
    /// Parallel builds of single mutants.
    builds: usize = 0,
    /// Memory for all programs together, in MB.
    memory: u64 = 0,
    /// `.safe` gives faster tests and a slower build.
    optimize: enum { debug, safe } = .debug,
    /// Run at most one mutant for each line.
    one_per_line: bool = false,
};
