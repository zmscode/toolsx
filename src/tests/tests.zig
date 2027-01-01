//! Fails when a `test` block in the source is in no test program. Zig compiles a
//! test only when it analyzes the type that holds it, and it gives no message for
//! a test that it does not compile. See tests.md.
//!
//! `toolsx unrun-tests` runs the test step of the project, builds a copy of each
//! test program with `runner.zig` to get the names of its tests, and compares them
//! with the `test` blocks of the source.

const std = @import("std");
const writeSafe = @import("stdx").Io.Terminal.writeSafe;
const Allocator = std.mem.Allocator;
const Ast = std.zig.Ast;
const Io = std.Io;
const project = @import("../project.zig");
const style = @import("../style.zig");
const zig_build = @import("../zig_build.zig");

/// The largest source file that the tool reads.
const source_bytes_max = 16 * 1024 * 1024;

/// One `test` block in the source.
pub const Test = struct {
    /// The end of the compiled name: `test.name`, `decltest.name` or `test_0`.
    leaf: []const u8,
    /// The names of the types and functions around the block, the outer one first.
    chain: []const []const u8,
    /// The line of the block, from 1.
    line: usize,
    /// True when an `unrun-tests:allow` comment is on the line or the line above.
    allowed: bool,
};

/// One file of the project.
pub const Source = struct {
    /// The path relative to the project, for messages.
    path: []const u8,
    /// The absolute path, to compare with the root files of the programs.
    full_path: []const u8,
    /// The `test` blocks of the file, in order.
    tests: []const Test,
    /// True for each test that a program has. `markRun` sets it.
    ran: []bool,
};

/// One test program.
pub const Program = struct {
    /// The absolute path of its root file.
    root: []const u8,
    /// The names of its tests, as the compiler made them.
    names: []const []const u8,
};

/// A compiled test name without its file part.
pub const Compiled = struct {
    /// The names of the types, without the parts that the compiler adds.
    chain: []const []const u8,
    /// The end of the name, as `Test.leaf`.
    leaf: []const u8,
};

/// Why `findTests` failed.
pub const FindError = Allocator.Error || error{
    /// The file is not correct Zig.
    ParseFailed,
    /// A test name has an escape that Zig does not know.
    InvalidLiteral,
};

/// A type or a function that can hold tests.
const Scope = struct {
    first: Ast.TokenIndex,
    last: Ast.TokenIndex,
    /// Null for a type that the compiler names itself.
    name: ?[]const u8,
    /// Tests without a name are counted for each type, not for each function.
    is_type: bool,

    fn holds(scope: Scope, token: Ast.TokenIndex) bool {
        return token >= scope.first and token <= scope.last;
    }

    fn isBefore(_: void, a: Scope, b: Scope) bool {
        return a.first < b.first;
    }
};

/// The `test` blocks of one file, in order.
pub fn findTests(
    /// Memory for the result.
    arena: Allocator,
    /// The text of the file.
    source: [:0]const u8,
) FindError![]const Test {
    const tree = try Ast.parse(arena, source, .{ .mode = .zig });
    if (tree.errors.len > 0) return error.ParseFailed;

    const scopes = try findScopes(arena, tree);
    const nodes = try testNodes(arena, tree);
    const tests = try arena.alloc(Test, nodes.len);
    // The tests without a name so far, for each type and, last, for the file.
    const unnamed = try arena.alloc(u32, scopes.len + 1);
    @memset(unnamed, 0);

    for (nodes, tests) |node, *found| {
        const token = tree.firstToken(node);
        const location = tree.tokenLocation(0, token);
        found.* = .{
            .leaf = try leafName(arena, tree, node, &unnamed[innermostType(scopes, token)]),
            .chain = try chainAt(arena, scopes, token),
            .line = location.line + 1,
            .allowed = isAllowed(source, location.line_start),
        };
    }

    return tests;
}

/// The types and functions of the file, sorted, so that an outer one is first.
fn findScopes(arena: Allocator, tree: Ast) Allocator.Error![]const Scope {
    var scopes: std.ArrayList(Scope) = .empty;

    // Node 0 is the file itself.
    for (1..tree.nodes.len) |index| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(index));
        var members: [2]Ast.Node.Index = undefined;
        const is_function = tree.nodeTag(node) == .fn_decl;
        if (!is_function and tree.fullContainerDecl(&members, node) == null) continue;

        const first = tree.firstToken(node);
        var parameters: [1]Ast.Node.Index = undefined;
        const name = if (is_function)
            identifierName(tree, tree.fullFnProto(&parameters, node).?.name_token.?)
        else
            constantName(tree, first);
        try scopes.append(arena, .{
            .first = first,
            .last = tree.lastToken(node),
            .name = name,
            .is_type = !is_function,
        });
    }
    std.mem.sort(Scope, scopes.items, {}, Scope.isBefore);

    return scopes.items;
}

/// The name in `const Name = struct`, where `first` is the first token of the type.
/// Null when the type is not the value of a constant.
fn constantName(tree: Ast, first: Ast.TokenIndex) ?[]const u8 {
    if (first < 2 or tree.tokenTag(first - 1) != .equal) return null;

    // `const Name: type =` has tokens between the name and the `=`.
    var token = first - 1;
    while (token > 0) {
        token -= 1;
        const tag = tree.tokenTag(token);
        if (tag == .keyword_const or tag == .keyword_var) return identifierName(tree, token + 1);
        if (tag == .semicolon or tag == .l_brace or tag == .r_brace) return null;
    }

    return null;
}

/// A name without the `@"..."` around it.
fn identifierName(tree: Ast, token: Ast.TokenIndex) []const u8 {
    const text = tree.tokenSlice(token);
    if (!std.mem.startsWith(u8, text, "@\"")) return text;

    return text[2 .. text.len - 1];
}

fn testNodes(arena: Allocator, tree: Ast) Allocator.Error![]const Ast.Node.Index {
    var nodes: std.ArrayList(Ast.Node.Index) = .empty;

    for (0..tree.nodes.len) |index| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(index));
        if (tree.nodeTag(node) == .test_decl) try nodes.append(arena, node);
    }
    std.mem.sort(Ast.Node.Index, nodes.items, tree, isNodeBefore);

    return nodes.items;
}

fn isNodeBefore(tree: Ast, a: Ast.Node.Index, b: Ast.Node.Index) bool {
    return tree.firstToken(a) < tree.firstToken(b);
}

/// The index of the innermost type that holds `token`, or `scopes.len` for the file.
fn innermostType(scopes: []const Scope, token: Ast.TokenIndex) usize {
    var found = scopes.len;

    for (scopes, 0..) |scope, index| {
        if (scope.is_type and scope.holds(token)) found = index;
    }

    return found;
}

fn chainAt(arena: Allocator, scopes: []const Scope, token: Ast.TokenIndex) Allocator.Error![]const []const u8 {
    var chain: std.ArrayList([]const u8) = .empty;

    for (scopes) |scope| {
        if (!scope.holds(token)) continue;
        if (scope.name) |name| try chain.append(arena, name);
    }

    return chain.items;
}

/// The end of the compiled name. The compiler numbers the tests without a name in
/// each type from 0.
fn leafName(
    arena: Allocator,
    tree: Ast,
    node: Ast.Node.Index,
    unnamed_count: *u32,
) FindError![]const u8 {
    const token = tree.nodeData(node).opt_token_and_node[0].unwrap() orelse {
        defer unnamed_count.* += 1;
        return std.fmt.allocPrint(arena, "test_{d}", .{unnamed_count.*});
    };

    if (tree.tokenTag(token) != .string_literal) {
        return std.fmt.allocPrint(arena, "decltest.{s}", .{identifierName(tree, token)});
    }
    const name = try std.zig.string_literal.parseAlloc(arena, tree.tokenSlice(token));

    return std.fmt.allocPrint(arena, "test.{s}", .{name});
}

/// True when the line at `line_start` has `// unrun-tests:allow: <reason>`, or the
/// line above it is such a comment.
fn isAllowed(source: []const u8, line_start: usize) bool {
    const line_end = std.mem.findScalarPos(u8, source, line_start, '\n') orelse source.len;
    if (hasReason(source[line_start..line_end])) return true;
    if (line_start == 0) return false;

    const above_end = line_start - 1;
    const above_start = if (std.mem.findScalarLast(u8, source[0..above_end], '\n')) |newline|
        newline + 1
    else
        0;
    const above = std.mem.trimStart(u8, source[above_start..above_end], " ");

    return std.mem.startsWith(u8, above, "//") and hasReason(above);
}

fn hasReason(line: []const u8) bool {
    const marker = "// unrun-tests:allow:";
    const at = std.mem.find(u8, line, marker) orelse return false;

    return std.mem.trim(u8, line[at + marker.len ..], " \r").len > 0;
}

/// Splits `rest`, a compiled test name without its file part, as
/// `List(u32).test.push`. Returns null when `rest` has no test part.
pub fn splitName(
    /// Memory for the chain.
    arena: Allocator,
    /// The name after the file part and its `.`.
    rest: []const u8,
) Allocator.Error!?Compiled {
    var chain: std.ArrayList([]const u8) = .empty;
    var start: usize = 0;

    while (!isLeaf(rest[start..])) {
        const end = segmentEnd(rest, start) orelse return null;
        try chain.append(arena, plainName(rest[start..end]));
        start = end + 1;
    }

    return .{ .chain = chain.items, .leaf = rest[start..] };
}

fn isLeaf(text: []const u8) bool {
    if (std.mem.startsWith(u8, text, "test.")) return true;
    if (std.mem.startsWith(u8, text, "decltest.")) return true;
    if (!std.mem.startsWith(u8, text, "test_")) return false;

    const digits = text["test_".len..];
    for (digits) |byte| {
        if (!std.ascii.isDigit(byte)) return false;
    }

    return digits.len > 0;
}

/// The index of the `.` that ends the type name at `start`. A `.` in brackets,
/// as in the arguments of a generic type, does not end it.
fn segmentEnd(text: []const u8, start: usize) ?usize {
    var depth: u32 = 0;
    var quote: ?u8 = null;
    var index = start;

    while (index < text.len) : (index += 1) {
        const byte = text[index];
        if (quote) |open| {
            if (byte == '\\') index += 1 else if (byte == open) quote = null;
            continue;
        }
        switch (byte) {
            // A string in the arguments can hold brackets.
            '"', '\'' => quote = if (depth > 0) byte else null,
            '(', '[', '{' => depth += 1,
            ')', ']', '}' => depth -|= 1,
            '.' => if (depth == 0) return index,
            else => {},
        }
    }

    return null;
}

/// A type name without the arguments of a generic type, and without the number
/// that the compiler gives a type that has no name.
fn plainName(segment: []const u8) []const u8 {
    var name = segment[0 .. std.mem.findScalar(u8, segment, '(') orelse segment.len];

    for ([_][]const u8{ "__struct_", "__enum_", "__union_", "__opaque_" }) |mark| {
        if (std.mem.find(u8, name, mark)) |at| name = name[0..at];
    }

    return name;
}

/// The file part of the names of `file_path` in a program with `root_path`. Null
/// when the program cannot hold the file, which is outside the root directory.
fn filePart(arena: Allocator, root_path: []const u8, file_path: []const u8) Allocator.Error!?[]const u8 {
    if (std.mem.eql(u8, file_path, root_path)) return std.fs.path.stem(root_path);

    const directory = std.fs.path.dirname(root_path) orelse return null;
    if (!std.mem.startsWith(u8, file_path, directory)) return null;
    if (file_path.len <= directory.len or file_path[directory.len] != std.fs.path.sep) return null;

    const relative = file_path[directory.len + 1 ..];
    // A link can point to a file that has a different end.
    if (!std.mem.endsWith(u8, relative, ".zig")) return null;
    const part = try arena.dupe(u8, relative[0 .. relative.len - ".zig".len]);
    std.mem.replaceScalar(u8, part, std.fs.path.sep, '.');

    return part;
}

/// A name of a program that starts with the file part of one source.
const Candidate = struct {
    index: usize,
    compiled: Compiled,
};

fn findCandidates(arena: Allocator, program: Program, source: Source) Allocator.Error![]const Candidate {
    var found: std.ArrayList(Candidate) = .empty;
    const part = try filePart(arena, program.root, source.full_path) orelse return found.items;

    for (program.names, 0..) |name, index| {
        if (name.len <= part.len or name[part.len] != '.') continue;
        if (!std.mem.startsWith(u8, name, part)) continue;

        const compiled = try splitName(arena, name[part.len + 1 ..]) orelse continue;
        try found.append(arena, .{ .index = index, .compiled = compiled });
    }

    return found.items;
}

/// Sets `ran` for each test that `program` has.
pub fn markRun(
    /// Memory for the work. The function frees nothing.
    arena: Allocator,
    /// The files of the project.
    sources: []const Source,
    /// The test program.
    program: Program,
) Allocator.Error!void {
    const taken = try arena.alloc(bool, program.names.len);
    @memset(taken, false);
    const matches = try arena.alloc(Matches, sources.len);
    for (matches, sources) |*match, source| {
        match.* = .{
            .source = source,
            .candidates = try findCandidates(arena, program, source),
            .found = try arena.alloc(bool, source.tests.len),
        };
        @memset(match.found, false);
    }

    // First each test whose types also match. A generic type gives many names.
    for (matches) |match| matchTypes(match, taken);

    // The compiler names some types itself. Then the file and the test name match.
    // A deeper file goes first: its names also start as those of a file above it.
    std.mem.sort(Matches, matches, {}, Matches.isDeeper);
    for (matches) |match| matchNames(match, taken);

    for (matches) |match| {
        for (match.source.ran, match.found) |*ran, found| ran.* = ran.* or found;
    }
}

/// The tests of one file that one program has.
const Matches = struct {
    source: Source,
    candidates: []const Candidate,
    found: []bool,

    fn isDeeper(_: void, a: Matches, b: Matches) bool {
        return a.source.full_path.len > b.source.full_path.len;
    }
};

fn matchTypes(match: Matches, taken: []bool) void {
    for (match.source.tests, match.found) |test_block, *found| {
        for (match.candidates) |candidate| {
            if (!std.mem.eql(u8, candidate.compiled.leaf, test_block.leaf)) continue;
            if (!isSameChain(candidate.compiled.chain, test_block.chain)) continue;
            found.* = true;
            taken[candidate.index] = true;
        }
    }
}

/// Gives each name that no test has yet to at most one test with the same end.
fn matchNames(match: Matches, taken: []bool) void {
    for (match.source.tests, match.found) |test_block, *found| {
        if (found.*) continue;
        for (match.candidates) |candidate| {
            if (taken[candidate.index]) continue;
            if (!std.mem.eql(u8, candidate.compiled.leaf, test_block.leaf)) continue;
            found.* = true;
            taken[candidate.index] = true;
            break;
        }
    }
}

fn isSameChain(a: []const []const u8, b: []const []const u8) bool {
    if (a.len != b.len) return false;

    for (a, b) |left, right| {
        if (!std.mem.eql(u8, left, right)) return false;
    }

    return true;
}

/// Writes each test that no program has, and a summary. Returns their number.
pub fn writeReport(
    /// The files of the project, after `markRun` for each program.
    sources: []const Source,
    /// Where the report goes.
    terminal: Io.Terminal,
) Io.Terminal.SetColorError!usize {
    const out = terminal.writer;
    var file_count: usize = 0;
    var test_count: usize = 0;
    var missing_count: usize = 0;

    for (sources) |source| {
        if (source.tests.len == 0) continue;
        file_count += 1;
        test_count += source.tests.len;

        var missing: usize = 0;
        for (source.tests, source.ran) |test_block, ran| {
            if (!ran and !test_block.allowed) missing += 1;
        }
        if (missing == 0) continue;
        missing_count += missing;

        if (missing == source.tests.len and missing > 1) {
            try writeError(terminal, source.path, ":", .{});
            try out.print(" none of its {d} tests runs. Import the file in a `test {{}}` block.\n", .{missing});
            continue;
        }
        for (source.tests, source.ran) |test_block, ran| {
            if (!ran and !test_block.allowed) try writeMissing(terminal, source.path, test_block);
        }
    }
    const never: style.Role = if (missing_count > 0) .failure else .success;
    try out.print("tests: {d}, files: {d}, ", .{ test_count, file_count });
    try style.print(terminal, never, "never run: {d}", .{missing_count});
    try out.writeByte('\n');

    return missing_count;
}

/// Writes the place of a fault and the word `error:`.
fn writeError(
    terminal: Io.Terminal,
    path: []const u8,
    comptime suffix: []const u8,
    args: anytype,
) Io.Terminal.SetColorError!void {
    try style.printPlace(terminal, path, suffix, args);
    try terminal.writer.writeByte(' ');
    try style.print(terminal, .failure, "error:", .{});
}

fn writeMissing(terminal: Io.Terminal, path: []const u8, test_block: Test) Io.Terminal.SetColorError!void {
    const out = terminal.writer;
    try writeError(terminal, path, ":{d}:", .{test_block.line});
    try out.writeByte(' ');

    if (std.mem.startsWith(u8, test_block.leaf, "test.")) {
        // The name has its escapes decoded, so it can hold control characters.
        try out.writeAll("test \"");
        try writeSafe(out, test_block.leaf["test.".len..]);
        try out.writeByte('"');
    } else if (std.mem.startsWith(u8, test_block.leaf, "decltest.")) {
        try out.writeAll("test ");
        try writeSafe(out, test_block.leaf["decltest.".len..]);
    } else {
        try out.writeAll("test {}");
    }
    try out.writeAll(" never runs. Import its file or name its type in a `test {}` block.\n");
}

/// The `.zig` files of the entries, sorted. An empty entry is the whole package.
fn collectPaths(arena: Allocator, io: Io, entries: []const []const u8) ![]const []const u8 {
    var paths: std.ArrayList([]const u8) = .empty;

    for (entries) |entry| {
        const path = if (entry.len == 0) "." else std.mem.trimEnd(u8, entry, "/");
        if (std.mem.endsWith(u8, path, ".zig")) {
            try paths.append(arena, path);
            continue;
        }
        const stat = try Io.Dir.cwd().statFile(io, path, .{});
        if (stat.kind == .directory) try walkDirectory(arena, io, path, &paths);
    }
    std.mem.sort([]const u8, paths.items, {}, isPathBefore);

    return paths.items;
}

fn walkDirectory(arena: Allocator, io: Io, path: []const u8, paths: *std.ArrayList([]const u8)) !void {
    var directory = try Io.Dir.cwd().openDir(io, path, .{ .iterate = true });
    defer directory.close(io);
    var walker = try directory.walkSelectively(arena);
    defer walker.deinit();

    while (try walker.next(io)) |entry| {
        if (entry.kind == .directory and !project.isSkipped(entry.basename)) try walker.enter(io, entry);
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.path, ".zig")) continue;

        const found = if (std.mem.eql(u8, path, "."))
            try arena.dupe(u8, entry.path)
        else
            try std.fmt.allocPrint(arena, "{s}/{s}", .{ path, entry.path });
        try paths.append(arena, found);
    }
}

fn isPathBefore(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}

/// Reads each file and finds its tests. A file that does not parse is reported
/// and not checked: no program can hold it.
fn readSources(arena: Allocator, io: Io, paths: []const []const u8, terminal: Io.Terminal) ![]const Source {
    var sources: std.ArrayList(Source) = .empty;

    for (paths) |path| {
        const text = try Io.Dir.cwd().readFileAllocOptions(io, path, arena, .limited(source_bytes_max), .of(u8), 0);
        const tests = findTests(arena, text) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.ParseFailed, error.InvalidLiteral => {
                try style.printPlace(terminal, path, ":", .{});
                try terminal.writer.writeByte(' ');
                try style.print(terminal, .warning, "warning:", .{});
                try terminal.writer.writeAll(" not checked, does not parse\n");
                continue;
            },
        };
        const ran = try arena.alloc(bool, tests.len);
        @memset(ran, false);
        try sources.append(arena, .{
            .path = path,
            .full_path = try Io.Dir.cwd().realPathFileAlloc(io, path, arena),
            .tests = tests,
            .ran = ran,
        });
    }

    return sources.items;
}

/// A test runner that writes the names of the tests and runs none.
const runner_source = @embedFile("runner.zig");
/// Where the copies of the test programs go.
const work_directory = ".zig-cache/toolsx/unrun";
/// The most test programs that build at the same time. A build uses much memory.
const builds_max = 4;

/// One copy of a test program, and the names that it wrote.
const Listing = struct {
    argv: []const []const u8,
    binary: []const u8,
    cwd: ?[]const u8,
    /// The memory of `names` and `failure`. Each task has its own.
    memory: std.heap.ArenaAllocator,
    /// The names, separated by zero bytes.
    names: []const u8 = "",
    /// Why the tool got no names, or null.
    failure: ?[]const u8 = null,

    fn list(listing: *Listing, io: Io) !void {
        const arena = listing.memory.allocator();
        const cwd: std.process.Child.Cwd = if (listing.cwd) |path| .{ .path = path } else .inherit;
        const built = try std.process.run(arena, io, .{ .argv = listing.argv, .cwd = cwd });
        if (built.term != .exited or built.term.exited != 0) {
            listing.failure = built.stderr;
            return;
        }
        const listed = try std.process.run(arena, io, .{ .argv = &.{listing.binary}, .cwd = cwd });
        if (listed.term != .exited or listed.term.exited != 0) {
            listing.failure = listed.stderr;
            return;
        }
        listing.names = listed.stdout;
    }
};

fn listNames(io: Io, permits: *Io.Semaphore, listing: *Listing) Io.Cancelable!void {
    try permits.wait(io);
    defer permits.post(io);
    listing.list(io) catch |err| {
        listing.failure = @errorName(err);
    };
}

/// Each test program of `built`, with the names of its tests. It builds a copy of
/// each with a runner that writes the names. Null after it writes an error.
fn listPrograms(
    arena: Allocator,
    gpa: Allocator,
    io: Io,
    terminal: Io.Terminal,
    built: zig_build.Result,
) !?[]const Program {
    const commands = built.commands;
    try Io.Dir.cwd().createDirPath(io, work_directory);
    const work = try Io.Dir.cwd().realPathFileAlloc(io, work_directory, arena);
    const runner = try std.fs.path.join(arena, &.{ work, "runner.zig" });
    try Io.Dir.cwd().writeFile(io, .{ .sub_path = runner, .data = runner_source });

    const listings = try arena.alloc(Listing, commands.len);
    for (listings, commands, 0..) |*listing, command, index| {
        const binary = try std.fmt.allocPrint(arena, "{s}{c}{d}", .{ work, std.fs.path.sep, index });
        const argv = try zig_build.listArgs(arena, command.argv, runner, binary);
        listing.* = .{ .argv = argv, .binary = binary, .cwd = command.cwd, .memory = .init(gpa) };
    }
    defer for (listings) |*listing| listing.memory.deinit();

    var permits: Io.Semaphore = .{ .permits = @min(builds_max, std.Thread.getCpuCount() catch 1) };
    var group: Io.Group = .init;
    defer group.cancel(io);
    for (listings) |*listing| group.async(io, listNames, .{ io, &permits, listing });
    try group.await(io);

    return try readListings(arena, io, terminal, built, listings);
}

fn readListings(
    arena: Allocator,
    io: Io,
    terminal: Io.Terminal,
    built: zig_build.Result,
    listings: []const Listing,
) !?[]const Program {
    var programs: std.ArrayList(Program) = .empty;
    for (built.commands, listings) |command, listing| {
        const root = try zig_build.rootPath(arena, command) orelse continue;
        if (listing.failure) |failure| {
            // `zig build` already showed why a program does not compile.
            const reason = if (built.passed) failure else "See the errors of zig build above.";
            try style.print(terminal, .failure, "error:", .{});
            try terminal.writer.print(" cannot list the tests of {s}. {s}\n", .{ root, reason });

            return null;
        }
        var names: std.ArrayList([]const u8) = .empty;
        var parts = std.mem.tokenizeScalar(u8, try arena.dupe(u8, listing.names), 0);
        while (parts.next()) |name| try names.append(arena, name);
        const path = try Io.Dir.cwd().realPathFileAlloc(io, root, arena);
        try programs.append(arena, .{ .root = path, .names = names.items });
    }

    return programs.items;
}

/// Writes each `test` block of the files in `paths` that no program of `built`
/// has. Returns true when there is none.
pub fn report(
    /// Memory for the work. The function frees nothing.
    arena: Allocator,
    /// Memory for the builds.
    gpa: Allocator,
    /// The system interface.
    io: Io,
    /// Where the report goes.
    terminal: Io.Terminal,
    /// The compile commands of the test programs.
    built: zig_build.Result,
    /// The directories and `.zig` files to check.
    paths: []const []const u8,
    /// The files and directories that are not checked.
    excluded: []const []const u8,
) !bool {
    if (built.commands.len == 0) {
        try style.print(terminal, .failure, "error:", .{});
        try terminal.writer.writeAll(" no test program. Does the step run a test?\n");

        return false;
    }
    const programs = try listPrograms(arena, gpa, io, terminal, built) orelse return false;
    var checked: std.ArrayList([]const u8) = .empty;
    for (try collectPaths(arena, io, paths)) |path| {
        if (!project.isExcluded(path, excluded)) try checked.append(arena, path);
    }
    const sources = try readSources(arena, io, checked.items, terminal);
    for (programs) |program| try markRun(arena, sources, program);

    return try writeReport(sources, terminal) == 0;
}

test {
    _ = @import("tests_test.zig");
}
