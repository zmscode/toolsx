//! Checks that the declarations of a project have doc comments, as the style guide
//! of `stdx` tells. `toolsx docs --check` calls `run`. See check.md.
//!
//! It reads syntax only and knows no types. It reads no test files, because the API
//! pages do not show them.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Ast = std.zig.Ast;
const Io = std.Io;
const lint = @import("../lint/lint.zig");
const project = @import("../project.zig");
const style = @import("../style.zig");
const config_file = @import("config.zig");

const Rules = config_file.Rules;

/// The name of a rule.
pub const Rule = std.meta.FieldEnum(Rules);

/// One declaration that breaks a rule.
pub const Finding = struct {
    /// The line, from 1.
    line: usize,
    /// The column, from 1.
    column: usize,
    /// The rule that is broken.
    rule: Rule,
    /// `.warn` or `.reject`.
    level: lint.Level,
    /// What is wrong.
    message: []const u8,
};

/// Where the members are. Only a struct can be a tuple, with fields that have no name.
const Place = enum { file, struct_type, other_type };

/// One parsed file and what was found in it. Everything lives in `arena`.
const Checker = struct {
    arena: Allocator,
    tree: Ast,
    rules: Rules,
    findings: std.ArrayList(Finding) = .empty,
    /// The names of the constants that stand for a declaration of another file.
    aliases: std.StringHashMapUnmanaged(void) = .empty,

    fn report(
        checker: *Checker,
        token: Ast.TokenIndex,
        rule: Rule,
        comptime message: []const u8,
        args: anytype,
    ) Allocator.Error!void {
        const level = switch (rule) {
            inline else => |tag| @field(checker.rules, @tagName(tag)),
        };
        // `.log` is a level of `lint` only.
        if (level == .allow or level == .log) return;

        const at = checker.tree.tokenLocation(0, token);
        if (lint.isAllowed(checker.tree.source, at.line_start, "// docs:allow ", @tagName(rule))) return;

        try checker.findings.append(checker.arena, .{
            .line = at.line + 1,
            .column = at.column + 1,
            .rule = rule,
            .level = level,
            .message = try std.fmt.allocPrint(checker.arena, message, args),
        });
    }

    fn isDocumented(checker: *const Checker, first: Ast.TokenIndex) bool {
        return first > 0 and checker.tree.tokenTag(first - 1) == .doc_comment;
    }

    /// True when the doc comment before `first` has a code block.
    fn hasExample(checker: *const Checker, first: Ast.TokenIndex) bool {
        var token = first;
        while (token > 0 and checker.tree.tokenTag(token - 1) == .doc_comment) {
            token -= 1;
            if (std.mem.find(u8, checker.tree.tokenSlice(token), "```") != null) return true;
        }

        return false;
    }

    /// The members of a file or of a public type.
    fn checkMembers(checker: *Checker, members: []const Ast.Node.Index, place: Place) Allocator.Error!void {
        const tree = &checker.tree;
        for (members) |member| {
            if (tree.fullVarDecl(member)) |declaration| {
                try checker.checkVariable(declaration, place == .file);
                continue;
            }
            if (tree.fullContainerField(member)) |field| {
                // A bare tag of an enum parses as a field of a tuple.
                if (!field.ast.tuple_like or place == .other_type) try checker.checkField(field);
                continue;
            }
            var buffer: [1]Ast.Node.Index = undefined;
            const proto = tree.fullFnProto(&buffer, member) orelse continue;
            try checker.checkFunction(member, proto, place == .file);
        }
    }

    fn checkVariable(checker: *Checker, declaration: Ast.full.VarDecl, is_file: bool) Allocator.Error!void {
        const name_token = declaration.ast.mut_token + 1;
        const name = checker.tree.tokenSlice(name_token);
        const value = declaration.ast.init_node.unwrap();
        if (value) |node| {
            if (checker.isAlias(node)) return checker.aliases.put(checker.arena, name, {});
        }
        const first = declaration.visib_token orelse declaration.extern_export_token orelse
            declaration.threadlocal_token orelse declaration.comptime_token orelse
            declaration.ast.mut_token;

        if (declaration.visib_token == null) {
            if (!is_file or checker.isDocumented(first)) return;

            return checker.report(name_token, .private_globals, "private '{s}' has no label", .{name});
        }
        if (!checker.isDocumented(first)) {
            try checker.report(name_token, .declarations, "public '{s}' has no doc comment", .{name});
        }
        const node = value orelse return;
        var buffer: [2]Ast.Node.Index = undefined;
        if (checker.tree.fullContainerDecl(&buffer, node)) |container| {
            if (!checker.hasExample(first)) {
                try checker.report(name_token, .examples, "public type '{s}' has no example", .{name});
            }

            return checker.checkMembers(container.ast.members, checker.placeOf(container));
        }
        try checker.checkErrorSet(node);
    }

    fn placeOf(checker: *const Checker, container: Ast.full.ContainerDecl) Place {
        const keyword = checker.tree.tokenTag(container.ast.main_token);

        return if (keyword == .keyword_struct) .struct_type else .other_type;
    }

    /// True for an import, and for a name that comes from one. These take the doc
    /// comment of the declaration that they name.
    fn isAlias(checker: *const Checker, node: Ast.Node.Index) bool {
        const tree = &checker.tree;
        var current = node;
        while (tree.nodeTag(current) == .field_access) current = tree.nodeData(current).node_and_token[0];
        const token = tree.nodeMainToken(current);
        const text = tree.tokenSlice(token);
        if (tree.nodeTag(current) == .identifier) return checker.aliases.contains(text);
        if (tree.tokenTag(token) != .builtin) return false;

        return std.mem.eql(u8, text, "@import") or std.mem.eql(u8, text, "@This");
    }

    /// The names of an error set, also of one that is joined with `||`.
    fn checkErrorSet(checker: *Checker, node: Ast.Node.Index) Allocator.Error!void {
        const tree = &checker.tree;
        if (tree.nodeTag(node) == .merge_error_sets) {
            const left, const right = tree.nodeData(node).node_and_node;
            try checker.checkErrorSet(left);

            return checker.checkErrorSet(right);
        }
        if (tree.nodeTag(node) != .error_set_decl) return;
        const opening, const closing = tree.nodeData(node).token_and_token;
        var token = opening + 1;
        while (token < closing) : (token += 1) {
            if (tree.tokenTag(token) != .identifier or checker.isDocumented(token)) continue;
            const name = tree.tokenSlice(token);
            try checker.report(token, .members, "error '{s}' has no doc comment", .{name});
        }
    }

    fn checkField(checker: *Checker, field: Ast.full.ContainerField) Allocator.Error!void {
        const token = field.ast.main_token;
        const name = checker.tree.tokenSlice(token);
        // `_` makes an enum non-exhaustive. It is not a tag.
        if (std.mem.eql(u8, name, "_")) return;
        if (checker.isDocumented(field.comptime_token orelse token)) return;

        try checker.report(token, .members, "field or tag '{s}' has no doc comment", .{name});
    }

    fn checkFunction(
        checker: *Checker,
        node: Ast.Node.Index,
        proto: Ast.full.FnProto,
        is_file: bool,
    ) Allocator.Error!void {
        const visibility = proto.visib_token orelse return;
        const name_token = proto.name_token orelse return;
        const name = checker.tree.tokenSlice(name_token);
        // `std` calls the `main` of the root file.
        if (is_file and std.mem.eql(u8, name, "main")) return;

        if (!checker.isDocumented(visibility)) {
            try checker.report(name_token, .declarations, "public '{s}' has no doc comment", .{name});
        }
        if (!checker.hasExample(visibility)) {
            try checker.report(name_token, .examples, "public function '{s}' has no example", .{name});
        }
        try checker.checkParameters(proto, name);
        try checker.checkReturnedType(node, proto);
    }

    fn checkParameters(checker: *Checker, proto: Ast.full.FnProto, function: []const u8) Allocator.Error!void {
        var parameters = proto.iterate(&checker.tree);
        while (parameters.next()) |parameter| {
            if (parameter.first_doc_comment != null) continue;
            const token = parameter.name_token orelse continue;
            const name = checker.tree.tokenSlice(token);
            const names = .{ name, function };
            try checker.report(token, .parameters, "parameter '{s}' of '{s}' has no doc comment", names);
        }
    }

    /// The members of the type that a function such as `List(T)` returns.
    fn checkReturnedType(
        checker: *Checker,
        node: Ast.Node.Index,
        proto: Ast.full.FnProto,
    ) Allocator.Error!void {
        const tree = &checker.tree;
        const returned = proto.ast.return_type.unwrap() orelse return;
        if (!std.mem.eql(u8, tree.tokenSlice(tree.firstToken(returned)), "type")) return;
        if (tree.nodeTag(node) != .fn_decl) return;

        const body = tree.nodeData(node).node_and_node[1];
        var statement_buffer: [2]Ast.Node.Index = undefined;
        const statements = tree.blockStatements(&statement_buffer, body) orelse return;
        for (statements) |statement| {
            if (tree.nodeTag(statement) != .@"return") continue;
            const value = tree.nodeData(statement).opt_node.unwrap() orelse continue;
            var buffer: [2]Ast.Node.Index = undefined;
            const container = tree.fullContainerDecl(&buffer, value) orelse continue;
            try checker.checkMembers(container.ast.members, checker.placeOf(container));
        }
    }
};

/// The findings of one file, in the order of the source.
///
/// Errors:
/// - `error.ParseFailed`: the file is not correct Zig.
/// - `error.OutOfMemory`.
pub fn checkSource(
    /// Owns the result, and the memory of the check.
    arena: Allocator,
    /// The level of each rule.
    rules: Rules,
    /// The text of a Zig file.
    source: [:0]const u8,
) (Allocator.Error || error{ParseFailed})![]const Finding {
    var checker: Checker = .{
        .arena = arena,
        .tree = try Ast.parse(arena, source, .{ .mode = .zig }),
        .rules = rules,
    };
    if (checker.tree.errors.len > 0) return error.ParseFailed;

    if (checker.tree.tokenTag(0) != .container_doc_comment) {
        try checker.report(0, .module_comment, "the file has no `//!` comment", .{});
    }
    try checker.checkMembers(checker.tree.rootDecls(), .file);

    return checker.findings.items;
}

/// True for a file that the API pages do not show.
pub fn isTestFile(
    /// The system interface.
    io: Io,
    /// The directory that `path` starts from.
    root: Io.Dir,
    /// A path of a file.
    path: []const u8,
) bool {
    // A benchmark file is like a test: it is not part of the API.
    if (std.mem.endsWith(u8, path, "_bench.zig")) return true;

    return std.mem.endsWith(u8, path, "_test.zig") or project.isInTestsDirectory(io, root, path);
}

/// The number of files and findings of a run.
const Tally = struct {
    file_count: u32 = 0,
    error_count: u32 = 0,
    warning_count: u32 = 0,
};

fn writeFinding(terminal: Io.Terminal, path: []const u8, finding: Finding) !void {
    const is_warning = finding.level == .warn;
    const severity = if (is_warning) "warning" else "error";
    try style.print(terminal, .place, "{s}:{d}:{d}:", .{ path, finding.line, finding.column });
    try terminal.writer.writeByte(' ');
    try style.print(terminal, if (is_warning) .warning else .failure, "{s}:", .{severity});
    try terminal.writer.print(" {s} ", .{finding.message});
    try style.print(terminal, .note, "[{t}]", .{finding.rule});
    try terminal.writer.writeByte('\n');
}

/// Checks one file, writes its findings and counts them.
fn checkFile(
    arena: Allocator,
    io: Io,
    rules: Rules,
    path: []const u8,
    terminal: Io.Terminal,
    tally: *Tally,
) !void {
    const bytes_max: Io.Limit = .limited(16 * 1024 * 1024);
    const source = try Io.Dir.cwd().readFileAllocOptions(io, path, arena, bytes_max, .of(u8), 0);
    tally.file_count += 1;
    const findings = checkSource(arena, rules, source) catch |err| {
        if (err != error.ParseFailed) return err;
        tally.error_count += 1;
        try style.print(terminal, .place, "{s}:", .{path});
        try terminal.writer.writeAll(" not checked, does not parse\n");

        return;
    };
    for (findings) |finding| {
        if (finding.level == .warn) tally.warning_count += 1 else tally.error_count += 1;
        try writeFinding(terminal, path, finding);
    }
}

/// Checks the `.zig` files of `paths`. Returns 1 when a `.reject` rule is broken
/// or a file does not parse, else 0.
pub fn run(
    /// The process.
    init: std.process.Init,
    /// The level of each rule.
    rules: Rules,
    /// Files and directories to check.
    paths: []const []const u8,
    /// The paths that the project excludes.
    excluded: []const []const u8,
    /// The colour mode of the output.
    mode: Io.Terminal.Mode,
) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    var buffer: [4096]u8 = undefined;
    var stdout = Io.File.stdout().writerStreaming(io, &buffer);
    const terminal: Io.Terminal = .{ .writer = &stdout.interface, .mode = mode };

    var tally: Tally = .{};
    var file_arena: std.heap.ArenaAllocator = .init(init.gpa);
    defer file_arena.deinit();
    for (try lint.collectPaths(arena, io, paths, excluded)) |path| {
        const relative = std.mem.cutPrefix(u8, path, "./") orelse path;
        // A build script has no API pages.
        if (isTestFile(io, .cwd(), relative) or std.mem.eql(u8, relative, "build.zig")) continue;
        _ = file_arena.reset(.retain_capacity);
        try checkFile(file_arena.allocator(), io, rules, path, terminal, &tally);
    }

    const errors: style.Role = if (tally.error_count > 0) .failure else .success;
    const warnings: style.Role = if (tally.warning_count > 0) .warning else .success;
    try stdout.interface.print("files: {d}, ", .{tally.file_count});
    try style.print(terminal, errors, "errors: {d}", .{tally.error_count});
    try stdout.interface.writeAll(", ");
    try style.print(terminal, warnings, "warnings: {d}", .{tally.warning_count});
    try stdout.interface.writeByte('\n');
    try stdout.interface.flush();

    return @intFromBool(tally.error_count > 0);
}

test {
    _ = @import("tests/check_test.zig");
}
