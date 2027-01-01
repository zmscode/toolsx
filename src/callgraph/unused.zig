//! Finds the functions that the source declares and no build compiles. The
//! compiler only compiles what something uses, so these are not in the AIR. The
//! source then says if other code names them.
//!
//! It knows no types, so a name that two functions have counts for both. It thus
//! misses some unused functions, and does not add wrong ones for this reason.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Ast = std.zig.Ast;
const air = @import("air.zig");

/// A source file of the project.
pub const File = struct {
    /// The path from the project directory, as a `Source` of the graph has it.
    path: []const u8,
    text: [:0]const u8,
};

/// A declared function.
pub const Function = struct {
    name: []const u8,
    path: []const u8,
    /// The line of the declaration, from 1.
    line: u32,
    is_pub: bool,
};

pub const Result = struct {
    /// No build compiles them, and no other code names them.
    unused: []const Function,
    /// No build compiles them, but code names them: code for a different target,
    /// code that runs at comptime, or code that no build reaches.
    not_compiled: []const Function,
};

pub const FindError = Allocator.Error || error{
    /// A file is not correct Zig.
    ParseFailed,
};

/// What the source says of one function.
const Declared = struct {
    function: Function,
    /// The times that the name is inside the function itself.
    own_count: u32,
    is_inline: bool,
    returns_type: bool,
};

const Source = struct {
    arena: Allocator,
    declared: std.ArrayList(Declared) = .empty,
    /// The times that each name is in the files, as a name or as a string.
    mentions: std.StringHashMapUnmanaged(u32) = .empty,
    /// The number of functions that have each name.
    declarations: std.StringHashMapUnmanaged(u32) = .empty,

    fn read(source: *Source, file: File) FindError!void {
        const tree = try Ast.parse(source.arena, file.text, .{ .mode = .zig });
        if (tree.errors.len > 0) return error.ParseFailed;

        for (0..tree.tokens.len) |index| {
            const name = mentioned(tree, @intCast(index)) orelse continue;
            try count(source.arena, &source.mentions, name);
        }
        for (0..tree.nodes.len) |index| {
            const node: Ast.Node.Index = @fromBackingInt(@intCast(index));
            if (tree.nodeTag(node) == .fn_decl) try source.declare(tree, node, file.path);
        }
    }

    fn declare(source: *Source, tree: Ast, node: Ast.Node.Index, path: []const u8) Allocator.Error!void {
        var buffer: [1]Ast.Node.Index = undefined;
        const proto = tree.fullFnProto(&buffer, node) orelse return;
        const name_token = proto.name_token orelse return;
        const name = tree.tokenSlice(name_token);
        const first = tree.firstToken(node);

        var own_count: u32 = 0;
        var token = first;
        while (token <= tree.lastToken(node)) : (token += 1) {
            const found = mentioned(tree, token) orelse continue;
            if (std.mem.eql(u8, found, name)) own_count += 1;
        }
        const return_type = proto.ast.return_type.unwrap();
        const inline_token = proto.extern_export_inline_token;

        try count(source.arena, &source.declarations, name);
        try source.declared.append(source.arena, .{
            .function = .{
                .name = name,
                .path = path,
                .line = @intCast(tree.tokenLocation(0, first).line + 1),
                .is_pub = proto.visib_token != null,
            },
            .own_count = own_count,
            .is_inline = if (inline_token) |found| tree.tokenTag(found) == .keyword_inline else false,
            .returns_type = if (return_type) |found| std.mem.eql(u8, tree.getNodeSource(found), "type") else false,
        });
    }

    /// True when code outside the function names it. The other functions with the
    /// same name have it one time each, where they declare it.
    fn isNamed(source: Source, declared: Declared) bool {
        const name = declared.function.name;
        const others = source.declarations.get(name).? - 1;

        return source.mentions.get(name).? > declared.own_count + others;
    }
};

/// The name that a token has, or null. A string counts, as `@field` takes one.
fn mentioned(tree: Ast, token: Ast.TokenIndex) ?[]const u8 {
    const tag = tree.tokenTag(token);
    if (tag != .identifier and tag != .string_literal) return null;
    const text = tree.tokenSlice(token);
    if (tag == .identifier and !std.mem.startsWith(u8, text, "@")) return text;

    return std.mem.trim(u8, text, "@\"");
}

fn count(arena: Allocator, map: *std.StringHashMapUnmanaged(u32), name: []const u8) Allocator.Error!void {
    const entry = try map.getOrPutValue(arena, name, 0);
    entry.value_ptr.* += 1;
}

/// What the graph of the builds has.
const Compiled = struct {
    /// `file:line` of each function with a body.
    places: std.StringHashMapUnmanaged(void) = .empty,
    /// The last part of the name of each function with no body, such as an
    /// `inline` function.
    bodiless: std.StringHashMapUnmanaged(void) = .empty,

    fn init(arena: Allocator, program: air.Program) Allocator.Error!Compiled {
        var compiled: Compiled = .{};
        for (program.nodes) |node| {
            if (node.kind != .function) continue;
            const source = node.source orelse {
                const dot = std.mem.findLastAny(u8, node.name, "./");
                try compiled.bodiless.put(arena, node.name[if (dot) |at| at + 1 else 0..], {});
                continue;
            };
            if (source.module.len > 0) continue;
            try compiled.places.put(arena, try place(arena, source.file, source.line), {});
        }

        return compiled;
    }
};

fn place(arena: Allocator, path: []const u8, line: u32) Allocator.Error![]const u8 {
    return std.fmt.allocPrint(arena, "{s}:{d}", .{ path, line });
}

/// The functions of `files` that `program` does not have.
pub fn find(
    /// An arena, because the function frees nothing.
    arena: Allocator,
    /// Each source file of the project.
    files: []const File,
    /// The joined graph of the builds, before `graph.view`.
    program: air.Program,
) FindError!Result {
    var source: Source = .{ .arena = arena };
    for (files) |file| try source.read(file);
    const compiled: Compiled = try .init(arena, program);

    var unused: std.ArrayList(Function) = .empty;
    var not_compiled: std.ArrayList(Function) = .empty;
    for (source.declared.items) |declared| {
        const function = declared.function;
        if (compiled.places.contains(try place(arena, function.path, function.line))) continue;
        if (!source.isNamed(declared)) {
            try unused.append(arena, function);
            continue;
        }
        // A used `inline` function has no body, and a type function runs at comptime.
        if (declared.is_inline and compiled.bodiless.contains(function.name)) continue;
        if (declared.returns_type) continue;
        try not_compiled.append(arena, function);
    }

    return .{ .unused = unused.items, .not_compiled = not_compiled.items };
}

/// `result` without the functions that the user says are used. An entry is a name,
/// or a path and a name, such as `src/a.zig:run`.
pub fn without(arena: Allocator, result: Result, roots: []const []const u8) Allocator.Error!Result {
    return .{
        .unused = try withoutRoots(arena, result.unused, roots),
        .not_compiled = try withoutRoots(arena, result.not_compiled, roots),
    };
}

fn withoutRoots(arena: Allocator, functions: []const Function, roots: []const []const u8) Allocator.Error![]const Function {
    var kept: std.ArrayList(Function) = .empty;
    for (functions) |function| {
        const is_root = for (roots) |root| {
            const path, const name = std.mem.cutScalarLast(u8, root, ':') orelse .{ function.path, root };
            if (std.mem.eql(u8, path, function.path) and std.mem.eql(u8, name, function.name)) break true;
        } else false;
        if (!is_root) try kept.append(arena, function);
    }

    return kept.items;
}

test {
    _ = @import("tests/unused_test.zig");
}
