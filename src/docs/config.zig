//! The `.docs` section of `toolsx.zon`.

const Level = @import("../lint/lint.zig").Level;

/// The level of each rule of `toolsx docs --check`.
pub const Rules = struct {
    /// A file without a `//!` comment.
    module_comment: Level = .allow,
    /// A public function, type, constant or variable without a `///` comment.
    declarations: Level = .allow,
    /// A field, enum tag or error name of a public type without a `///` comment.
    members: Level = .allow,
    /// A parameter of a public function without a `///` comment.
    parameters: Level = .allow,
    /// A private global of a file without a `///` label.
    private_globals: Level = .allow,
    /// A public function or type without a code block in its comment.
    examples: Level = .allow,
};

/// The rules of a project whose config gives none.
pub const default_rules: Rules = .{
    .module_comment = .reject,
    .declarations = .reject,
    .members = .warn,
    .parameters = .warn,
};

/// The settings of `toolsx docs`.
pub const Config = struct {
    /// The port of the server. 0 lets the system select a free port.
    server_port: u16 = 47180,
    /// Open the pages in a browser when the server starts.
    open_in_browser_after_start: bool = true,
    /// Null means `default_rules`. In a list of rules, a rule that is left out is `.allow`.
    rules: ?Rules = null,
};

/// The settings that `check` can change. Null keeps the value of `.docs`.
pub const Override = struct {
    /// Replaces the whole list of rules.
    rules: ?Rules = null,
};
