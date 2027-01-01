//! Reads the AIR that the patched compiler writes with `--verbose-air`, and gives
//! the functions and the edges between them. See `zig.patch`.
//!
//! It reads text only. It starts no program and reads no file.

const std = @import("std");
const Allocator = std.mem.Allocator;

/// The index of a node in `Program.nodes`.
pub const NodeIndex = enum(u32) { _ };

/// What a node is.
pub const NodeKind = enum {
    function,
    /// A container-level value, such as a vtable.
    value,
};

/// Where a declaration is.
pub const Source = struct {
    /// The name of the module, as `-M` gives it.
    module: []const u8,
    /// The path from the root directory of the module.
    file: []const u8,
    /// The line, from 1.
    line: u32,
};

/// One declaration, or one instance of a generic function.
pub const Node = struct {
    /// The module and the full name, such as `std/debug.print`, without the
    /// numbers that the compiler adds.
    name: []const u8,
    /// Null for a function with no body of its own, such as an `inline` function.
    source: ?Source,
    kind: NodeKind,
    /// The number of calls through a value for which no function is known.
    indirect_call_count: u32 = 0,
    /// True for an instance that the compiler named with a number. The number
    /// means nothing in a different program.
    is_instance: bool = false,
};

/// How one node uses another.
pub const EdgeKind = enum {
    call,
    inline_call,
    /// The address is used, but not called here.
    reference,
    /// A call through a value, and `to` is a function of the same type whose
    /// address is used.
    may_call,
};

/// One use of `to` in `from`.
pub const Edge = struct {
    from: NodeIndex,
    to: NodeIndex,
    kind: EdgeKind,
};

/// The graph of one compiled program.
pub const Program = struct {
    nodes: []const Node,
    /// Each edge once, in the order of its first use.
    edges: []const Edge,
};

pub const ParseError = Allocator.Error || error{
    /// A block has no `# Source:` line. The compiler does not have the patch.
    MissingSource,
    /// A `# Source:` line does not have a module, a file and a line.
    BadSource,
    /// The text ends in a block.
    Truncated,
    /// A call through a value has no type. The compiler has an older patch.
    OldPatch,
};

/// Reads the AIR of one program. Other lines, such as compile errors, are skipped.
///
/// ```zig
/// const program = try parse(arena, text);
/// for (program.edges) |edge| {
///     const from = program.nodes[@backingInt(edge.from)];
///     const to = program.nodes[@backingInt(edge.to)];
/// }
/// ```
///
/// The result points into `text` and into memory of `arena`.
///
/// Errors:
/// - `error.MissingSource`: the compiler does not have the patch.
/// - `error.BadSource`: a `# Source:` line is not complete.
/// - `error.Truncated`: the text ends in a block.
/// - `error.OldPatch`: a call through a value has no type.
/// - `error.OutOfMemory`: `arena` has no memory.
pub fn parse(
    /// An arena, because the function frees nothing.
    arena: Allocator,
    /// What the compiler wrote to standard error.
    text: []const u8,
) ParseError!Program {
    var reader: Reader = .{ .arena = arena };
    // A use can come before its target, so the nodes come first.
    try reader.declare(text);
    try reader.connect(text);
    try reader.linkValueCalls();

    return .{ .nodes = reader.nodes.items, .edges = reader.edges.keys() };
}

const source_prefix = "# Source: ";
const type_prefix = "# Type: ";
const function_prefix = "# Begin Function AIR: ";
const value_prefix = "# Begin Value: ";
const end_prefix = "# End ";
const function_mark = "(function '";

/// The first line of a block.
const Header = struct {
    kind: NodeKind,
    /// The name without its module.
    fqn: []const u8,

    fn read(line: []const u8) ?Header {
        const kind: NodeKind, const rest = if (std.mem.cutPrefix(u8, line, function_prefix)) |rest|
            .{ .function, rest }
        else if (std.mem.cutPrefix(u8, line, value_prefix)) |rest|
            .{ .value, rest }
        else
            return null;

        return .{ .kind = kind, .fqn = std.mem.cutSuffix(u8, rest, ":") orelse rest };
    }
};

const Reader = struct {
    arena: Allocator,
    nodes: std.ArrayList(Node) = .empty,
    edges: std.array_hash_map.Auto(Edge, void) = .empty,
    /// Each name that the text gives to a node.
    names: std.StringHashMapUnmanaged(NodeIndex) = .empty,
    /// Each block, by its `# Source:` line and its name. The compiler can write
    /// one block two times.
    functions: std.StringHashMapUnmanaged(NodeIndex) = .empty,
    values: std.StringHashMapUnmanaged(NodeIndex) = .empty,
    /// The signature of each function that has a block.
    signatures: std.AutoHashMapUnmanaged(NodeIndex, []const u8) = .empty,
    /// Each call through a value, by its caller and its signature.
    value_calls: std.ArrayList(ValueCall) = .empty,

    const ValueCall = struct { owner: NodeIndex, signature: []const u8 };

    /// Makes a node for each block.
    fn declare(reader: *Reader, text: []const u8) ParseError!void {
        var source: ?[]const u8 = null;
        var fn_type: ?[]const u8 = null;
        var in_block = false;
        var lines = std.mem.splitScalar(u8, text, '\n');
        while (lines.next()) |line| {
            if (in_block) {
                in_block = !std.mem.startsWith(u8, line, end_prefix);
                continue;
            }
            if (std.mem.startsWith(u8, line, source_prefix)) source = line;
            if (std.mem.startsWith(u8, line, type_prefix)) fn_type = line[type_prefix.len..];
            const header = Header.read(line) orelse continue;
            const node = try reader.declareOne(header, source orelse return error.MissingSource);
            if (fn_type) |found| try reader.signatures.put(reader.arena, node, try signature(reader.arena, found));
            source = null;
            fn_type = null;
            in_block = true;
        }
        if (in_block) return error.Truncated;
    }

    fn declareOne(reader: *Reader, header: Header, source_line: []const u8) ParseError!NodeIndex {
        const source = try readSource(source_line);
        const name = try std.mem.concat(reader.arena, u8, &.{ source.module, "/", header.fqn });
        const map = switch (header.kind) {
            .function => &reader.functions,
            .value => &reader.values,
        };
        const key = try std.mem.concat(reader.arena, u8, &.{ source_line, "\x00", header.fqn });
        const entry = try map.getOrPut(reader.arena, key);
        if (!entry.found_existing) {
            const plain = try withoutNumbers(reader.arena, name);
            entry.value_ptr.* = try reader.addNode(.{
                .name = plain,
                .source = source,
                .kind = header.kind,
                .is_instance = plain.len != name.len,
            });
        }
        try reader.names.put(reader.arena, name, entry.value_ptr.*);

        return entry.value_ptr.*;
    }

    fn addNode(reader: *Reader, node: Node) Allocator.Error!NodeIndex {
        const index: NodeIndex = @fromBackingInt(@intCast(reader.nodes.items.len));
        try reader.nodes.append(reader.arena, node);

        return index;
    }

    /// Makes the edges from the lines of each block.
    fn connect(reader: *Reader, text: []const u8) ParseError!void {
        var source: []const u8 = "";
        var block: ?Block = null;
        var lines = std.mem.splitScalar(u8, text, '\n');
        while (lines.next()) |line| {
            if (block) |*open| {
                if (std.mem.startsWith(u8, line, end_prefix)) {
                    block = null;
                } else try reader.readLine(open, line);
                continue;
            }
            if (std.mem.startsWith(u8, line, source_prefix)) source = line;
            const header = Header.read(line) orelse continue;
            const map = switch (header.kind) {
                .function => &reader.functions,
                .value => &reader.values,
            };
            const key = try std.mem.concat(reader.arena, u8, &.{ source, "\x00", header.fqn });
            block = .{ .kind = header.kind, .owner = map.get(key).? };
        }
    }

    fn readLine(reader: *Reader, block: *Block, line: []const u8) ParseError!void {
        const text = std.mem.trimStart(u8, line, " ");
        const indent = line.len - text.len;
        if (block.kind == .value) return reader.readOperands(block.owner, text);
        if (block.inlined.getLastOrNull()) |inner| {
            if (indent == inner.indent and std.mem.startsWith(u8, text, "}")) {
                _ = block.inlined.pop();
                return;
            }
        }
        // The statistics of the block are comments.
        if (std.mem.startsWith(u8, text, "#")) return;

        const owner = if (block.inlined.getLastOrNull()) |inner| inner.node else block.owner;
        const instruction = Instruction.read(text) orelse return reader.readOperands(owner, text);
        switch (instruction.tag) {
            .inline_block => {
                const target = try reader.functionNamed(instruction.operands) orelse return;
                try reader.addEdge(owner, target, .inline_call);
                try block.inlined.append(reader.arena, .{ .node = target, .indent = indent });
            },
            .call => try reader.readCall(owner, instruction.operands),
            // Debug data names functions that the code does not use.
            .debug => {},
            .other => try reader.readOperands(owner, instruction.operands),
        }
    }

    /// Reads the operands of a call: the target, then the arguments.
    fn readCall(reader: *Reader, owner: NodeIndex, operands: []const u8) ParseError!void {
        // A target that is an instruction, such as `%4`, is known at run time only.
        if (!std.mem.startsWith(u8, operands, "<")) {
            const found = calleeType(operands) orelse return error.OldPatch;
            const call: ValueCall = .{ .owner = owner, .signature = try signature(reader.arena, found) };
            try reader.value_calls.append(reader.arena, call);
            return reader.readOperands(owner, operands);
        }
        const split = std.mem.find(u8, operands, ">, [") orelse operands.len;
        var callee: Scanner = .{ .text = operands[0..split] };
        while (callee.next()) |use| {
            const target = try reader.resolve(use) orelse continue;
            try reader.addEdge(owner, target, .call);
        }
        try reader.readOperands(owner, operands[split..]);
    }

    /// Adds a reference for each function and value that `text` names.
    fn readOperands(reader: *Reader, owner: NodeIndex, text: []const u8) Allocator.Error!void {
        var scanner: Scanner = .{ .text = text };
        while (scanner.next()) |use| {
            const target = try reader.resolve(use) orelse continue;
            try reader.addEdge(owner, target, .reference);
        }
    }

    fn functionNamed(reader: *Reader, text: []const u8) Allocator.Error!?NodeIndex {
        var scanner: Scanner = .{ .text = text };
        while (scanner.next()) |use| {
            if (use.form == .function) return reader.resolve(use);
        }

        return null;
    }

    /// The node that a use names. Null for an address that is not of a
    /// declaration with a block.
    fn resolve(reader: *Reader, use: Use) Allocator.Error!?NodeIndex {
        if (reader.names.get(use.name)) |index| return index;
        if (use.form == .address) return reader.resolveMember(use.name);

        const name = try withoutNumbers(reader.arena, use.name);
        const entry = try reader.names.getOrPut(reader.arena, name);
        if (!entry.found_existing) {
            entry.value_ptr.* = try reader.addNode(.{ .name = name, .source = null, .kind = .function });
        }

        return entry.value_ptr.*;
    }

    /// The value that has the member, for a name such as `root/a.table.first`.
    fn resolveMember(reader: *Reader, name: []const u8) ?NodeIndex {
        var end = name.len;
        while (std.mem.findLastAny(u8, name[0..end], ".[")) |cut| : (end = cut) {
            const index = reader.names.get(name[0..cut]) orelse continue;
            if (reader.nodes.items[@backingInt(index)].kind == .value) return index;
        }

        return null;
    }

    /// Gives each call through a value an edge to each function that it can
    /// reach: one of the same signature whose address is used. A call with none
    /// is counted on its caller.
    fn linkValueCalls(reader: *Reader) Allocator.Error!void {
        var candidates: std.StringHashMapUnmanaged(std.ArrayList(NodeIndex)) = .empty;
        var taken: std.AutoHashMapUnmanaged(NodeIndex, void) = .empty;
        for (reader.edges.keys()) |edge| {
            if (edge.kind != .reference) continue;
            const found = reader.signatures.get(edge.to) orelse continue;
            if ((try taken.getOrPut(reader.arena, edge.to)).found_existing) continue;
            const entry = try candidates.getOrPutValue(reader.arena, found, .empty);
            try entry.value_ptr.append(reader.arena, edge.to);
        }
        for (reader.value_calls.items) |call| {
            const targets = candidates.get(call.signature) orelse {
                reader.nodes.items[@backingInt(call.owner)].indirect_call_count += 1;
                continue;
            };
            for (targets.items) |target| try reader.addEdge(call.owner, target, .may_call);
        }
    }

    fn addEdge(reader: *Reader, from: NodeIndex, to: NodeIndex, kind: EdgeKind) Allocator.Error!void {
        // A value can hold its own address.
        if (from == to and kind == .reference) return;
        try reader.edges.put(reader.arena, .{ .from = from, .to = to, .kind = kind }, {});
    }
};

/// The block that `connect` is in.
const Block = struct {
    kind: NodeKind,
    owner: NodeIndex,
    /// The inline functions that the current line is in.
    inlined: std.ArrayList(struct { node: NodeIndex, indent: usize }) = .empty,
};

/// A line such as `%5!= call(..)`.
const Instruction = struct {
    tag: Tag,
    /// The text after the first parenthesis.
    operands: []const u8,

    fn read(line: []const u8) ?Instruction {
        if (!std.mem.startsWith(u8, line, "%")) return null;
        const equals = std.mem.find(u8, line, "= ") orelse return null;
        const rest = line[equals + 2 ..];
        const open = std.mem.findScalar(u8, rest, '(') orelse return null;
        const name = rest[0..open];
        return .{ .tag = Tag.named(name), .operands = rest[open + 1 ..] };
    }

    const Tag = enum {
        call,
        inline_block,
        debug,
        other,

        fn named(name: []const u8) Tag {
            if (std.mem.eql(u8, name, "dbg_inline_block")) return .inline_block;
            if (std.mem.startsWith(u8, name, "dbg_")) return .debug;
            const is_call = std.mem.eql(u8, name, "call") or std.mem.startsWith(u8, name, "call_");

            return if (is_call) .call else .other;
        }
    };
};

/// A name in the operands.
const Use = struct {
    form: enum {
        /// `(function 'module/name')`
        function,
        /// `&module/name`
        address,
    },
    name: []const u8,
};

/// Finds each use in a line. It skips string literals.
const Scanner = struct {
    text: []const u8,
    index: usize = 0,

    fn next(scanner: *Scanner) ?Use {
        const text = scanner.text;
        while (std.mem.findAnyPos(u8, text, scanner.index, "\"&(")) |start| {
            scanner.index = start + 1;
            switch (text[start]) {
                '"' => scanner.index = stringEnd(text, start),
                '&' => {
                    const name = addressName(text[start + 1 ..]) orelse continue;
                    scanner.index += name.len;

                    return .{ .form = .address, .name = name };
                },
                else => {
                    const rest = std.mem.cutPrefix(u8, text[start..], function_mark) orelse continue;
                    const len = std.mem.find(u8, rest, "')") orelse continue;
                    scanner.index = start + function_mark.len + len;

                    return .{ .form = .function, .name = rest[0..len] };
                },
            }
        }

        return null;
    }
};

/// The type in the operands of a call through a value, such as
/// `%4!: fn (u32) void, [..])`. Null when there is none.
fn calleeType(operands: []const u8) ?[]const u8 {
    const colon = std.mem.find(u8, operands, ": ") orelse return null;
    const rest = operands[colon + 2 ..];
    var depth: usize = 0;
    for (rest, 0..) |byte, index| {
        switch (byte) {
            '(', '{', '[' => depth += 1,
            ')', '}', ']' => depth -|= 1,
            ',' => if (depth == 0 and std.mem.startsWith(u8, rest[index..], ", [")) return rest[0..index],
            else => {},
        }
    }

    return null;
}

/// A function type without its error set. Zig can give a function to a pointer
/// with a wider set, such as `anyerror`, so the sets must not decide.
fn signature(arena: Allocator, fn_type: []const u8) Allocator.Error![]const u8 {
    var depth: usize = 0;
    // The last space outside all brackets starts the return type.
    var space: usize = 0;
    for (fn_type, 0..) |byte, index| {
        switch (byte) {
            '(', '{', '[' => depth += 1,
            ')', '}', ']' => depth -|= 1,
            ' ' => if (depth == 0) {
                space = index;
            },
            '!' => if (depth == 0) {
                return std.mem.concat(arena, u8, &.{ fn_type[0 .. space + 1], fn_type[index..] });
            },
            else => {},
        }
    }

    return fn_type;
}

/// The index after the string literal that starts at `start`.
fn stringEnd(text: []const u8, start: usize) usize {
    var index = start + 1;
    while (index < text.len) : (index += 1) {
        if (text[index] == '\\') {
            index += 1;
        } else if (text[index] == '"') return index + 1;
    }

    return text.len;
}

/// The `module/name` at the start of `text`. A name can have brackets, such as
/// `std/atomic.Value(u8).load`, and it ends at the first mark outside them.
fn addressName(text: []const u8) ?[]const u8 {
    var slash: usize = 0;
    while (slash < text.len and isModuleByte(text[slash])) slash += 1;
    if (slash == 0 or slash == text.len or text[slash] != '/') return null;

    var depth: usize = 0;
    var index = slash + 1;
    while (index < text.len) : (index += 1) {
        switch (text[index]) {
            '(', '{' => depth += 1,
            ')', '}' => if (depth == 0) break else {
                depth -= 1;
            },
            ',', ' ', '>', ']' => if (depth == 0) break,
            '"' => index = stringEnd(text, index) - 1,
            else => {},
        }
    }

    return text[0..index];
}

fn isModuleByte(byte: u8) bool {
    return std.ascii.isAlphanumeric(byte) or std.mem.findScalar(u8, "_-.@", byte) != null;
}

/// Reads `# Source: module:file:line`. The compiler counts lines from 0.
fn readSource(line: []const u8) error{BadSource}!Source {
    const rest = line[source_prefix.len..];
    const module_end = std.mem.findScalar(u8, rest, ':') orelse return error.BadSource;
    const line_start = std.mem.findScalarLast(u8, rest, ':') orelse return error.BadSource;
    if (line_start == module_end) return error.BadSource;
    const number = std.fmt.parseInt(u32, rest[line_start + 1 ..], 10) catch return error.BadSource;

    return .{
        .module = rest[0..module_end],
        .file = rest[module_end + 1 .. line_start],
        .line = std.math.add(u32, number, 1) catch return error.BadSource,
    };
}

/// The name without the numbers of the compiler, such as `__func_854`. The
/// numbers change from one compilation to the next.
fn withoutNumbers(arena: Allocator, name: []const u8) Allocator.Error![]const u8 {
    const marks = [_][]const u8{ "__func_", "__struct_", "__anon_", "__enum_", "__union_" };
    if (std.mem.find(u8, name, "__") == null) return name;

    var result: std.ArrayList(u8) = .empty;
    var index: usize = 0;
    next_byte: while (index < name.len) {
        for (marks) |mark| {
            if (!std.mem.startsWith(u8, name[index..], mark)) continue;
            var end = index + mark.len;
            while (end < name.len and std.ascii.isDigit(name[end])) end += 1;
            if (end == index + mark.len) continue;
            index = end;
            continue :next_byte;
        }
        try result.append(arena, name[index]);
        index += 1;
    }

    return result.items;
}

test {
    _ = @import("tests/air_test.zig");
}
