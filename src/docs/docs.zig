//! Serves the API pages that Zig makes, on this computer only, and opens them in a
//! browser. `toolsx docs` builds the pages and runs it.
//!
//! The server stops on Ctrl-C, or on the close button of a page. A browser cannot
//! read the pages from a file, so they need a server.
//!
//! It listens on 127.0.0.1 and serves only the files in `app/`, and the two files
//! that Zig makes from the sources: `main.wasm` reads `sources.tar`. It also serves
//! the overview of a module, which is `<name>/<name>.md` in the sources. It reads a
//! file of Zig again for each request.
//!
//! `app/` is the pages, built from `web/` with `bun run build`. The program holds
//! those files, so a user needs no Bun. THIRD_PARTY.md tells what is in them.
//!
//! ```bash
//! toolsx docs
//! toolsx docs --port=8000 --no-open-browser src/root.zig
//! ```

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const style = @import("../style.zig");
const env = @import("env.zig");
/// What the server serves, and how.
pub const Args = struct {
    /// The directory with the pages.
    dir: []const u8,
    /// The port of the server. 0 lets the system select a free port.
    port: u16 = 47180,
    /// Do not open a browser.
    no_open_browser: bool = false,
    /// The directory of the module sources, for the overview pages. Without it,
    /// there are no overviews.
    source: ?[]const u8 = null,
};

/// A file of the pages.
pub const Page = struct {
    /// The name of the file.
    name: []const u8,
    /// The `content-type` header of the response.
    content_type: []const u8,
    /// The contents of a file of the app. `null` for a file in the directory.
    embedded: ?[]const u8 = null,
};

/// Each path that the server answers.
const pages = [_]struct { []const u8, Page }{
    app("/", "index.html", "text/html"),
    app("/app.js", "app.js", "application/javascript"),
    app("/index.css", "index.css", "text/css"),
    app("/inter-latin-wght-normal.woff2", "inter-latin-wght-normal.woff2", "font/woff2"),
    app("/martian-nerd-regular.woff2", "martian-nerd-regular.woff2", "font/woff2"),
    app("/martian-nerd-bold.woff2", "martian-nerd-bold.woff2", "font/woff2"),
    .{
        "/main.wasm",
        .{ .name = "main.wasm", .content_type = "application/wasm" },
    },
    .{
        "/sources.tar",
        .{ .name = "sources.tar", .content_type = "application/x-tar" },
    },
};

/// One entry of `pages` for a file of the app.
fn app(
    comptime path: []const u8,
    comptime name: []const u8,
    comptime content_type: []const u8,
) struct { []const u8, Page } {
    const contents = @embedFile("app/" ++ name);

    return .{ path, .{ .name = name, .content_type = content_type, .embedded = contents } };
}

/// The largest file that the server reads.
const file_bytes_max = 64 * 1024 * 1024;

/// Serves the pages until the user stops the process.
pub fn serve(init: std.process.Init, args: Args) !void {
    const io = init.io;

    var dir = Io.Dir.cwd().openDir(io, args.dir, .{}) catch |err|
        std.process.fatal("cannot open {s}: {t}", .{ args.dir, err });
    defer dir.close(io);
    var source: ?Io.Dir = null;
    if (args.source) |path| {
        source = Io.Dir.cwd().openDir(io, path, .{}) catch |err|
            std.process.fatal("cannot open {s}: {t}", .{ path, err });
    }
    defer if (source) |opened| opened.close(io);

    const address: Io.net.IpAddress = .{ .ip4 = .loopback(args.port) };
    // A stopped server can leave its port in `TIME_WAIT`, so the address is used
    // again. That also lets two servers share a port, so ask for a server first.
    if (args.port != 0 and answers(io, address)) {
        std.process.fatal(
            "port {d} is in use. Stop the other server, or add --port=0.",
            .{args.port},
        );
    }
    var server = address.listen(io, .{ .reuse_address = true }) catch |err| switch (err) {
        error.AddressInUse => std.process.fatal(
            "port {d} is in use. Stop the other server, or add --port=0.",
            .{args.port},
        ),
        // lint:allow switch_else: each other error stops the program in the same way.
        else => std.process.fatal("cannot listen on port {d}: {t}", .{ args.port, err }),
    };
    defer server.deinit(io);

    var url_buffer: [64]u8 = undefined;
    const port = server.socket.address.getPort();
    const url = try std.fmt.bufPrint(&url_buffer, "http://127.0.0.1:{d}/", .{port});

    var out = Io.File.stdout().writerStreaming(io, &.{});
    const color = try style.Modes.detect(io, init.environ_map);
    const terminal: Io.Terminal = .{ .writer = &out.interface, .mode = color.out };
    try out.interface.writeAll("docs: ");
    try style.print(terminal, .heading, "{s}", .{url});
    try style.print(terminal, .note, " (Ctrl-C stops the server)", .{});
    try out.interface.writeByte('\n');

    var arena: std.heap.ArenaAllocator = .init(init.gpa);
    defer arena.deinit();
    const about = try env.json(arena.allocator(), io, init.environ_map);

    var group: Io.Group = .init;
    defer group.cancel(io);
    if (!args.no_open_browser) group.async(io, openBrowser, .{ io, url });

    // The server runs until `accept` fails, which includes a cancel of this task.
    // The close button and Ctrl-C end the whole program instead.
    while (server.accept(io)) |stream| {
        group.async(io, serveConnection, .{ init.gpa, io, dir, source, about, stream });
    } else |err| return err;
}

/// Whether a server takes connections at `address`.
fn answers(io: Io, address: Io.net.IpAddress) bool {
    const stream = address.connect(io, .{ .mode = .stream }) catch return false;
    stream.close(io);
    return true;
}

/// Returns the file for the target of a request, or `null` if there is none.
pub fn route(
    /// The path of the request, with its query if it has one.
    target: []const u8,
) ?Page {
    const path = target[0 .. std.mem.findScalar(u8, target, '?') orelse target.len];
    for (pages) |entry| {
        if (std.mem.eql(u8, path, entry[0])) return entry[1];
    }

    return null;
}

/// Returns the module name in a request for an overview, such as `math` in
/// `/overview/math.md`, or `null` for each other target.
pub fn overviewName(
    /// The path of the request.
    target: []const u8,
) ?[]const u8 {
    const rest = std.mem.cutPrefix(u8, target, "/overview/") orelse return null;
    const name = std.mem.cutSuffix(u8, rest, ".md") orelse return null;
    if (name.len == 0) return null;
    // No `.` or `/`, so a request cannot leave the source directory.
    for (name) |byte| {
        if (!std.ascii.isAlphanumeric(byte) and byte != '_') return null;
    }

    return name;
}

/// Sends `<name>/<name>.md` from the sources, or status 404 when there is none.
fn sendOverview(
    gpa: std.mem.Allocator,
    io: Io,
    source: ?Io.Dir,
    name: []const u8,
    request: *std.http.Server.Request,
) !void {
    const missing: std.http.Server.Request.RespondOptions = .{ .status = .not_found };
    const opened = source orelse return request.respond("not found\n", missing);
    const path = try std.fmt.allocPrint(gpa, "{s}/{s}.md", .{ name, name });
    defer gpa.free(path);
    const contents = opened.readFileAlloc(io, path, gpa, .limited(file_bytes_max)) catch |err|
        switch (err) {
            error.FileNotFound => return request.respond("not found\n", missing),
            // lint:allow switch_else: each other error goes to the caller.
            else => return err,
        };
    defer gpa.free(contents);

    try send(request, .{ .name = path, .content_type = "text/markdown" }, contents);
}

/// Returns true when `source` imports a module by its name, such as
/// `@import("bench")`. The modules `std`, `builtin` and `root` do not count,
/// because each program has them.
pub fn importsModule(
    /// The text of a Zig file.
    source: [:0]const u8,
) bool {
    var tokens: std.zig.Tokenizer = .init(source);

    // Each token has at least one byte, and the last one is the end.
    for (0..source.len + 1) |_| {
        const token = tokens.next();
        if (token.tag == .eof) return false;
        if (token.tag != .builtin) continue;
        if (!std.mem.eql(u8, source[token.loc.start..token.loc.end], "@import")) continue;
        if (tokens.next().tag != .l_paren) continue;
        const name = tokens.next();
        if (name.tag != .string_literal) continue;
        if (isNamed(source[name.loc.start + 1 .. name.loc.end - 1])) return true;
    }

    return false;
}

/// True for the name of a module that a build gives, and not for a file.
fn isNamed(name: []const u8) bool {
    for ([_][]const u8{ "std", "builtin", "root" }) |each| {
        if (std.mem.eql(u8, name, each)) return false;
    }

    return !std.mem.endsWith(u8, name, ".zig") and !std.mem.endsWith(u8, name, ".zon");
}

/// Answers the requests of one connection, then closes it.
fn serveConnection(
    gpa: std.mem.Allocator,
    io: Io,
    dir: Io.Dir,
    source: ?Io.Dir,
    about: []const u8,
    stream: Io.net.Stream,
) void {
    defer stream.close(io);

    var receive_buffer: [8192]u8 = undefined;
    var send_buffer: [8192]u8 = undefined;
    var reader = stream.reader(io, &receive_buffer);
    var writer = stream.writer(io, &send_buffer);
    var server: std.http.Server = .init(&reader.interface, &writer.interface);

    while (server.reader.state == .ready) {
        // A browser closes a connection at any time, so this is not a failure.
        var request = server.receiveHead() catch return;
        respond(gpa, io, dir, source, about, &request) catch |err| {
            std.log.err("cannot serve {s}: {t}", .{ request.head.target, err });

            return;
        };
    }
}

/// Tells if a request is the one of the close button, which stops the server.
///
/// Returns `true` only for `POST /quit` with the header `x-stdx-docs: quit`. A page
/// from a different site cannot send that header, because the server refuses the
/// browser's permission request.
pub fn isQuit(
    /// The method of the request.
    method: std.http.Method,
    /// The path of the request.
    target: []const u8,
    /// The headers of the request.
    headers: []const std.http.Header,
) bool {
    if (method != .POST or !std.mem.eql(u8, target, "/quit")) return false;
    for (headers) |header| {
        if (!std.ascii.eqlIgnoreCase(header.name, "x-stdx-docs")) continue;

        return std.mem.eql(u8, header.value, "quit");
    }

    return false;
}

/// Returns `true` when the `Host` header names this computer.
pub fn isLocalHost(
    /// The headers of the request.
    headers: []const std.http.Header,
) bool {
    for (headers) |header| {
        if (!std.ascii.eqlIgnoreCase(header.name, "host")) continue;

        return std.mem.startsWith(u8, header.value, "127.0.0.1:") or
            std.mem.startsWith(u8, header.value, "localhost:");
    }

    return false;
}

/// Answers the close button, then stops the program with status 0.
///
/// Errors:
/// - An error of the connection or of the standard output, when the answer or
///   the message cannot be written.
fn quit(
    /// Writes the message to the terminal.
    io: Io,
    /// The request of the close button.
    request: *std.http.Server.Request,
) !noreturn {
    try request.respond("stopped\n", .{ .keep_alive = false });
    var out = Io.File.stdout().writerStreaming(io, &.{});
    try out.interface.writeAll("docs: stopped from the browser\n");
    std.process.exit(0);
}

/// Reads the headers of a request into `buffer`. Returns the part that it filled.
fn headersOf(
    /// A request whose body was not read yet.
    request: *const std.http.Server.Request,
    /// Gets the headers. It drops each header that does not fit.
    buffer: []std.http.Header,
) []const std.http.Header {
    var iterator = request.iterateHeaders();
    var count: usize = 0;
    while (count < buffer.len) : (count += 1) buffer[count] = iterator.next() orelse break;

    return buffer[0..count];
}

/// Sends the file that a request asks for, or status 404.
fn respond(
    gpa: std.mem.Allocator,
    io: Io,
    dir: Io.Dir,
    source: ?Io.Dir,
    about: []const u8,
    request: *std.http.Server.Request,
) !void {
    var headers: [64]std.http.Header = undefined;
    if (isQuit(request.head.method, request.head.target, headersOf(request, &headers))) {
        try quit(io, request);
    }
    if (std.mem.eql(u8, request.head.target, "/env.json")) {
        // A different site can point its own name at this computer. Its requests
        // then have that name as the host.
        if (!isLocalHost(headersOf(request, &headers))) {
            return request.respond("not found\n", .{ .status = .not_found });
        }

        return send(request, .{ .name = "env.json", .content_type = "application/json" }, about);
    }
    if (overviewName(request.head.target)) |name| {
        return sendOverview(gpa, io, source, name, request);
    }
    const page = route(request.head.target) orelse
        return request.respond("not found\n", .{ .status = .not_found });
    if (page.embedded) |contents| return send(request, page, contents);

    const contents = try dir.readFileAlloc(io, page.name, gpa, .limited(file_bytes_max));
    defer gpa.free(contents);

    try send(request, page, contents);
}

/// Sends one file with its headers.
fn send(request: *std.http.Server.Request, page: Page, contents: []const u8) !void {
    try request.respond(contents, .{ .extra_headers = &.{
        .{ .name = "content-type", .value = page.content_type },
        .{ .name = "cache-control", .value = "no-cache" },
    } });
}

/// Opens `url` in the default browser. A failure gives only a warning, because the
/// user can open the address.
fn openBrowser(io: Io, url: []const u8) void {
    const program = switch (builtin.os.tag) {
        .windows => "explorer",
        .macos => "open",
        // lint:allow switch_else: the other systems use the XDG command.
        else => "xdg-open",
    };
    var child = std.process.spawn(io, .{
        .argv = &.{ program, url },
        .stdin = .ignore,
        .stdout = .ignore,
        .stderr = .ignore,
    }) catch |err| return std.log.warn("cannot open a browser: {t}", .{err});
    _ = child.wait(io) catch |err| std.log.warn("cannot open a browser: {t}", .{err});
}

test {
    _ = @import("env.zig");
    _ = @import("tests/docs_test.zig");
}
