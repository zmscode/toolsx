//! The `.tools.trace` section of `toolsx.zon`.

/// The form of the output of `toolsx trace`.
pub const Format = enum {
    /// The report for a person.
    text,
    /// Each total as JSON.
    json,
    /// Each total as ZON.
    zon,
};

/// The settings of `toolsx trace`.
pub const Config = struct {
    /// The form of the output. `--format` replaces it.
    output_format: Format = .text,
};
