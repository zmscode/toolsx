//! The `.tools.callgraph` section of `toolsx.zon`.

/// The section.
pub const Config = struct {
    /// The compiler with `zig.patch`, which writes AIR. Null means that there is none.
    compiler_path: ?[]const u8 = null,
    /// Functions that you know are used, for example by an external caller, so
    /// `--unused` does not list them. A name, or `src/a.zig:name`.
    extra_roots: []const []const u8 = &.{},
    /// Functions that are recursive on purpose. A group with one of them is not
    /// shown.
    allowed_cycles: []const []const u8 = &.{},
};
