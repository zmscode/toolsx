//! The `.docs` section of `toolsx.zon`.

/// The settings of `toolsx docs`.
pub const Config = struct {
    /// The port of the server. 0 lets the system select a free port.
    server_port: u16 = 47180,
    /// Open the pages in a browser when the server starts.
    open_in_browser_after_start: bool = true,
};
