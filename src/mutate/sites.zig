//! Finds the mutants of one source file and writes the mutated copy. See mutate.md.
//!
//! All mutants of a file are in one copy. `mutate_rt.active` in the test runner
//! selects one at run time. A mutant evaluates each operand once, and the line
//! numbers of the copy are the same as in the source.

const std = @import("std");
const Ast = std.zig.Ast;
const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;

pub const Kind = enum { boundary, equality, logic, arithmetic, negation, boolean, condition, statement };

pub const Mutant = struct {
    id: u32,
    kind: Kind,
    line: u32,
    line_last: u32,
    column: u32,
    before: []const u8,
    after: []const u8,
    /// The trimmed first line, to find the mutant again after the file changes.
    line_text: []const u8,
    /// Arithmetic on constants only. The compiler can calculate it, and then the
    /// shared build cannot change it.
    constant: bool,
};

/// The first and last line of a function body.
pub const Lines = struct { first: u32, last: u32 };

pub const Generated = struct {
    source: []const u8,
    /// The mutants that are in `source`.
    mutants: []const Mutant,
    /// For a compile error that is not on the line of a mutant.
    functions: []const Lines,
    /// The number of IDs that this file uses. It does not change with `skipped`.
    id_count: u32,
    /// The line of the first helper, and the mutant ID of each helper line.
    helper_line: u32,
    helper_ids: []const u32,
};

pub const Ids = std.AutoHashMapUnmanaged(u32, void);

const Span = struct {
    start: u32 = 0,
    end: u32 = 0,

    fn holds(outer: Span, inner: Span) bool {
        return outer.start <= inner.start and inner.end <= outer.end;
    }
};

/// A part of the file, and whether its code runs at run time.
const Region = struct { span: Span, runs: bool };

/// A name that the compiler knows in `span`, such as a `comptime` parameter.
const Known = struct { span: Span, name: []const u8, parameter: bool };

const Form = enum { compare, arithmetic, negate, literal_true, literal_false, logic_and, logic_or, condition, skip, compound };

const Site = struct {
    span: Span,
    /// A wrapper is 0. It goes outside an operator that has the same span.
    depth: u8 = 1,
    form: Form,
    kind: Kind,
    /// The operands. A wrapper uses `left` for the code that it wraps.
    left: Span = .{},
    right: Span = .{},
    operator: []const u8 = "",
    mutated: []const u8 = "",
    /// A removal of a direct statement of a block.
    in_block: bool = false,
    /// Arithmetic on constants only.
    constant: bool = false,
    id: u32 = 0,

    fn isBefore(_: void, a: Site, b: Site) bool {
        if (a.span.start != b.span.start) return a.span.start < b.span.start;
        if (a.span.end != b.span.end) return a.span.end > b.span.end;
        return a.depth < b.depth;
    }
};

const Finder = struct {
    arena: Allocator,
    tree: Ast,
    regions: std.ArrayList(Region) = .empty,
    sites: std.ArrayList(Site) = .empty,
    known: std.ArrayList(Known) = .empty,
    /// Conditions of loops, and loop counter statements. See `findLoops`.
    loop_parts: std.AutoHashMapUnmanaged(Ast.Node.Index, void) = .empty,

    fn spanOf(finder: *const Finder, node: Ast.Node.Index) Span {
        const tree = &finder.tree;
        const first = tree.firstToken(node);
        const last = tree.lastToken(node);
        const end = tree.tokenStart(last) + tree.tokenSlice(last).len;

        return .{ .start = tree.tokenStart(first), .end = @intCast(end) };
    }

    fn text(finder: *const Finder, span: Span) []const u8 {
        return finder.tree.source[span.start..span.end];
    }

    /// True when the smallest region that holds `span` runs at run time.
    fn runs(finder: *const Finder, span: Span) bool {
        var best: ?Region = null;
        for (finder.regions.items) |region| {
            if (!region.span.holds(span)) continue;
            if (best == null or best.?.span.holds(region.span)) best = region;
        }

        return best != null and best.?.runs;
    }

    /// True when the compiler knows the value of `span`: a literal, a constant at
    /// container level or a `comptime` parameter. A test on two such values
    /// decides which code the compiler builds, so it gets no mutant.
    fn isKnown(finder: *const Finder, span: Span) bool {
        const source = finder.text(span);
        if (source.len == 0) return false;

        // Only a name or a field of a name. A call or an operator can run at run time.
        for (source) |byte| {
            if (!std.ascii.isAlphanumeric(byte) and byte != '_' and byte != '.') return isCharLiteral(source);
        }

        if (source[0] == '.' or std.ascii.isDigit(source[0])) return true;
        for ([_][]const u8{ "null", "true", "false", "undefined" }) |literal| {
            if (std.mem.eql(u8, source, literal)) return true;
        }

        const dot = std.mem.findScalar(u8, source, '.') orelse source.len;
        for (finder.known.items) |known| {
            if (!known.span.holds(span) or !std.mem.eql(u8, known.name, source[0..dot])) continue;
            // A field of a namespace can be a variable. A field of a `comptime`
            // parameter and `len` cannot.
            return dot == source.len or known.parameter or std.mem.eql(u8, source[dot..], ".len");
        }

        return false;
    }

    fn add(finder: *Finder, site: Site) !void {
        if (!finder.runs(site.span)) return;

        const source = finder.tree.source;
        const line_end = std.mem.findScalarPos(u8, source, site.span.start, '\n') orelse source.len;
        if (std.mem.find(u8, source[site.span.start..line_end], "mutate:skip") != null) return;

        try finder.sites.append(finder.arena, site);
    }
};

fn exclude(finder: *Finder, node: Ast.Node.Index) !void {
    try finder.regions.append(finder.arena, .{ .span = finder.spanOf(node), .runs = false });
}

/// Records which parts of the file run at run time.
fn addRegion(finder: *Finder, node: Ast.Node.Index) !void {
    const tree = &finder.tree;

    switch (tree.nodeTag(node)) {
        .fn_decl => {
            var buffer: [1]Ast.Node.Index = undefined;
            const proto = tree.fullFnProto(&buffer, node).?;
            const body = tree.nodeData(node).node_and_node[1];
            try addParameters(finder, proto, finder.spanOf(body));
            const returns_type = if (proto.ast.return_type.unwrap()) |return_type|
                std.mem.eql(u8, finder.text(finder.spanOf(return_type)), "type")
            else
                false;
            try finder.regions.append(finder.arena, .{ .span = finder.spanOf(body), .runs = !returns_type });
        },
        .test_decl, .@"comptime" => try exclude(finder, node),
        // lint:allow switch_else: Node.Tag has many tags
        else => try addTypeRegions(finder, node),
    }
}

fn addParameters(finder: *Finder, proto: Ast.full.FnProto, body: Span) !void {
    var params = proto.iterate(&finder.tree);

    while (params.next()) |param| {
        const token = param.comptime_noalias orelse continue;
        if (finder.tree.tokenTag(token) != .keyword_comptime) continue;
        const name = finder.tree.tokenSlice(param.name_token orelse continue);
        try finder.known.append(finder.arena, .{ .span = body, .name = name, .parameter = true });
    }
}

/// A constant of a container, which includes the file, is known in the container.
fn addConstants(finder: *Finder, node: Ast.Node.Index) !void {
    const tree = &finder.tree;
    var buffer: [2]Ast.Node.Index = undefined;
    const container = tree.fullContainerDecl(&buffer, node);
    const members = if (node == .root) tree.rootDecls() else if (container) |full| full.ast.members else return;
    const span: Span = if (node == .root) .{ .start = 0, .end = @intCast(tree.source.len) } else finder.spanOf(node);

    for (members) |member| {
        const decl = tree.fullVarDecl(member) orelse continue;
        if (tree.tokenTag(decl.ast.mut_token) != .keyword_const) continue;
        const name = tree.tokenSlice(decl.ast.mut_token + 1);
        try finder.known.append(finder.arena, .{ .span = span, .name = name, .parameter = false });
    }
}

fn isCharLiteral(source: []const u8) bool {
    return source.len >= 3 and source.len <= 8 and source[0] == '\'' and source[source.len - 1] == '\'';
}

/// Containers, types and other code that the compiler runs.
fn addTypeRegions(finder: *Finder, node: Ast.Node.Index) !void {
    const tree = &finder.tree;
    var buffer: [2]Ast.Node.Index = undefined;

    if (tree.fullContainerDecl(&buffer, node) != null) try exclude(finder, node);

    if (tree.fullVarDecl(node)) |decl| {
        if (decl.ast.type_node.unwrap()) |type_node| try exclude(finder, type_node);
        if (decl.comptime_token != null) try exclude(finder, node);
    }

    if (tree.fullArrayType(node)) |array| try exclude(finder, array.ast.elem_count);

    if (tree.fullSwitchCase(node)) |case| {
        for (case.ast.values) |value| try exclude(finder, value);
    }

    // `if (!ok) @compileError(...)` runs in the compiler.
    if (tree.fullIf(node)) |full| {
        const body = finder.text(finder.spanOf(full.ast.then_expr));
        if (std.mem.startsWith(u8, body, "@compileError")) try exclude(finder, full.ast.cond_expr);
    }

    if (tree.fullFor(node)) |loop| {
        if (loop.inline_token != null) {
            for (loop.ast.inputs) |input| try exclude(finder, input);
        }
    }

    if (tree.builtinCallParams(&buffer, node)) |params| {
        const name = tree.tokenSlice(tree.nodeMainToken(node));
        if (std.mem.eql(u8, name, "@TypeOf") or std.mem.eql(u8, name, "@compileError")) {
            try exclude(finder, node);
        }
        if (std.mem.eql(u8, name, "@as") and params.len > 0) try exclude(finder, params[0]);
    }
}

/// A mutant of a loop condition literal or a loop counter can only hang.
fn findLoops(finder: *Finder, node: Ast.Node.Index) !void {
    const tree = &finder.tree;
    const loop = tree.fullWhile(node) orelse return;

    try finder.loop_parts.put(finder.arena, loop.ast.cond_expr, {});
    if (loop.ast.cont_expr.unwrap()) |cont| try finder.loop_parts.put(finder.arena, cont, {});

    var buffer: [2]Ast.Node.Index = undefined;
    const statements = tree.blockStatements(&buffer, loop.ast.then_expr) orelse return;
    const condition = finder.text(finder.spanOf(loop.ast.cond_expr));

    for (statements) |statement| {
        if (!isAssign(tree.nodeTag(statement))) continue;

        const target = finder.text(finder.spanOf(tree.nodeData(statement).node_and_node[0]));
        if (std.mem.find(u8, condition, target) == null) continue;
        try finder.loop_parts.put(finder.arena, statement, {});
    }
}

fn isAssign(tag: Ast.Node.Tag) bool {
    return tag == .assign or compoundMutation(tag) != null;
}

fn compoundMutation(tag: Ast.Node.Tag) ?[]const u8 {
    return switch (tag) {
        .assign_add => "-=",
        .assign_sub => "+=",
        .assign_add_wrap => "-%=",
        .assign_sub_wrap => "+%=",
        .assign_add_sat => "-|=",
        .assign_sub_sat => "+|=",
        // lint:allow switch_else: Node.Tag has many tags
        else => null,
    };
}

/// The mutants of the code in statement positions.
fn addStatements(finder: *Finder, node: Ast.Node.Index) !void {
    const tree = &finder.tree;
    var buffer: [2]Ast.Node.Index = undefined;

    if (tree.blockStatements(&buffer, node)) |statements| {
        for (statements) |statement| {
            try addStatement(finder, statement, .block);
            try addProngs(finder, statement);
        }
    }

    // A body without braces and without `else` is also a statement.
    if (tree.fullIf(node)) |full| {
        if (full.ast.else_expr == .none) try addStatement(finder, full.ast.then_expr, .expression);
    }
    if (tree.fullFor(node)) |loop| {
        if (loop.ast.else_expr == .none) try addStatement(finder, loop.ast.then_expr, .expression);
    }
    if (tree.fullWhile(node)) |loop| {
        if (loop.ast.else_expr == .none) try addStatement(finder, loop.ast.then_expr, .expression);
        if (loop.ast.cont_expr.unwrap()) |cont| try addStatement(finder, cont, .expression);
    }

    const tag = tree.nodeTag(node);
    if (tag == .@"defer" or tag == .@"errdefer") try addStatement(finder, tree.nodeData(node).node, .expression);
}

/// The prongs of a `switch` that is a statement.
fn addProngs(finder: *Finder, node: Ast.Node.Index) !void {
    const full = finder.tree.fullSwitch(node) orelse return;

    for (full.ast.cases) |case_node| {
        const case = finder.tree.fullSwitchCase(case_node).?;
        try addStatement(finder, case.ast.target_expr, .expression);
    }
}

/// Where a statement is. A block accepts `if (c) a = b`. Other places need
/// an expression, so only calls and compound assignments change there.
const Position = enum { block, expression };

fn addStatement(finder: *Finder, node: Ast.Node.Index, position: Position) !void {
    const tree = &finder.tree;
    const span = finder.spanOf(node);
    const tag = tree.nodeTag(node);
    const counter = finder.loop_parts.contains(node);
    const fits = position == .block or tag != .assign;

    if (!counter and fits and isRemovable(finder, node)) {
        const in_block = position == .block;
        try finder.add(.{ .span = span, .depth = 0, .form = .skip, .kind = .statement, .left = span, .in_block = in_block });
    }

    const mutated = compoundMutation(tag) orelse return;
    const sides = tree.nodeData(node).node_and_node;

    try finder.add(.{
        .span = span,
        .form = .compound,
        .kind = .arithmetic,
        .left = finder.spanOf(sides[0]),
        .right = finder.spanOf(sides[1]),
        .operator = tree.tokenSlice(tree.nodeMainToken(node)),
        .mutated = mutated,
    });
}

/// A call or an assignment whose removal can still compile.
fn isRemovable(finder: *Finder, node: Ast.Node.Index) bool {
    const tree = &finder.tree;
    var tag = tree.nodeTag(node);
    var target = node;

    if (tag == .@"try") {
        target = tree.nodeData(node).node;
        tag = tree.nodeTag(target);
    }

    if (isAssign(tag)) {
        const sides = tree.nodeData(target).node_and_node;
        if (isUndefined(finder, sides[1])) return false;
        return !std.mem.eql(u8, finder.text(finder.spanOf(sides[0])), "_");
    }

    var buffer: [1]Ast.Node.Index = undefined;
    if (tree.fullCall(&buffer, target)) |call| {
        return !isQuiet(finder.text(finder.spanOf(call.ast.fn_expr)));
    }

    var params: [2]Ast.Node.Index = undefined;
    const arguments = tree.builtinCallParams(&params, target) orelse return false;
    const name = tree.tokenSlice(tree.nodeMainToken(target));
    if (std.mem.eql(u8, name, "@memset") and arguments.len == 2 and isUndefined(finder, arguments[1])) return false;

    return std.mem.startsWith(u8, name, "@mem");
}

/// A write of `undefined` fills memory that no correct test reads, so a mutant that
/// removes the write is noise.
fn isUndefined(finder: *Finder, node: Ast.Node.Index) bool {
    return std.mem.eql(u8, finder.text(finder.spanOf(node)), "undefined");
}

/// Calls whose removal a test cannot see, or that change the control flow.
fn isQuiet(callee: []const u8) bool {
    for ([_][]const u8{ "assert", "panic", "fatal", "exit", "print", "log." }) |word| {
        if (std.mem.find(u8, callee, word) != null) return true;
    }

    return false;
}

/// True when a second copy of `source` can go on one line.
fn canCopy(source: []const u8) bool {
    return std.mem.find(u8, source, "//") == null and std.mem.find(u8, source, "\\\\") == null;
}

/// True for code that the compiler usually runs, such as a type test.
fn isComptimeCode(source: []const u8) bool {
    for ([_][]const u8{
        "@typeInfo", "@TypeOf",   "@hasDecl", "@hasField", "@sizeOf",  "@bitSizeOf",
        "@alignOf",  "@typeName", "builtin.", "@This",     "comptime",
    }) |word| {
        if (std.mem.find(u8, source, word) != null) return true;
    }

    return isTypeName(source);
}

/// True when `source` looks like a type. Type tests run in the compiler.
fn isTypeName(source: []const u8) bool {
    for ([_][]const u8{ "bool", "void", "type", "usize", "isize", "anyerror" }) |name| {
        if (std.mem.eql(u8, source, name)) return true;
    }
    for ([_][]const u8{ "[", "?", "*" }) |prefix| {
        if (std.mem.startsWith(u8, source, prefix)) return true;
    }
    if (std.mem.endsWith(u8, source, ".type") or std.mem.endsWith(u8, source, ".child")) return true;
    if (source.len == 0) return false;

    // By the Zig naming rules, one `TitleCase` word names a type.
    if (std.ascii.isUpper(source[0]) and std.mem.findScalar(u8, source, '.') == null) return true;

    if (source.len < 2 or std.mem.findScalar(u8, "uif", source[0]) == null) return false;
    for (source[1..]) |byte| {
        if (!std.ascii.isDigit(byte)) return false;
    }

    return true;
}

const Binary = struct { form: Form, kind: Kind, mutated: []const u8 };

fn binaryMutation(tag: Ast.Node.Tag) ?Binary {
    return switch (tag) {
        .less_than => .{ .form = .compare, .kind = .boundary, .mutated = "<=" },
        .less_or_equal => .{ .form = .compare, .kind = .boundary, .mutated = "<" },
        .greater_than => .{ .form = .compare, .kind = .boundary, .mutated = ">=" },
        .greater_or_equal => .{ .form = .compare, .kind = .boundary, .mutated = ">" },
        .equal_equal => .{ .form = .compare, .kind = .equality, .mutated = "!=" },
        .bang_equal => .{ .form = .compare, .kind = .equality, .mutated = "==" },
        .add => .{ .form = .arithmetic, .kind = .arithmetic, .mutated = "-" },
        .sub => .{ .form = .arithmetic, .kind = .arithmetic, .mutated = "+" },
        .add_wrap => .{ .form = .arithmetic, .kind = .arithmetic, .mutated = "-%" },
        .sub_wrap => .{ .form = .arithmetic, .kind = .arithmetic, .mutated = "+%" },
        .add_sat => .{ .form = .arithmetic, .kind = .arithmetic, .mutated = "-|" },
        .sub_sat => .{ .form = .arithmetic, .kind = .arithmetic, .mutated = "+|" },
        .bool_and => .{ .form = .logic_and, .kind = .logic, .mutated = "or" },
        .bool_or => .{ .form = .logic_or, .kind = .logic, .mutated = "and" },
        // lint:allow switch_else: Node.Tag has many tags
        else => null,
    };
}

fn addBinary(finder: *Finder, node: Ast.Node.Index, mutation: Binary) !void {
    const tree = &finder.tree;
    const sides = tree.nodeData(node).node_and_node;
    const left = finder.spanOf(sides[0]);
    const right = finder.spanOf(sides[1]);
    if (isComptimeCode(finder.text(left)) or isComptimeCode(finder.text(right))) return;

    // Arithmetic decides no code, so a constant result can change at run time.
    if (mutation.form != .arithmetic and finder.isKnown(left) and finder.isKnown(right)) return;

    const logic = mutation.form == .logic_and or mutation.form == .logic_or;
    if (logic and !canCopy(finder.text(right))) return;

    try finder.add(.{
        .span = finder.spanOf(node),
        .form = mutation.form,
        .kind = mutation.kind,
        .left = left,
        .right = right,
        .operator = tree.tokenSlice(tree.nodeMainToken(node)),
        .mutated = mutation.mutated,
        .constant = mutation.form == .arithmetic and isConstant(finder, node),
    });
}

/// True when the compiler knows each name in `node`.
fn isConstant(finder: *const Finder, node: Ast.Node.Index) bool {
    const tree = &finder.tree;
    var token = tree.firstToken(node);

    while (token <= tree.lastToken(node)) : (token += 1) {
        if (tree.tokenTag(token) != .identifier) continue;
        if (tree.tokenTag(token - 1) == .period) continue; // a field of a known name
        if (std.zig.isPrimitive(tree.tokenSlice(token))) continue;
        const start = tree.tokenStart(token);
        const end = start + @as(u32, @intCast(tree.tokenSlice(token).len));
        if (!finder.isKnown(.{ .start = start, .end = end })) return false;
    }

    return true;
}

fn addExpression(finder: *Finder, node: Ast.Node.Index) !void {
    const tree = &finder.tree;
    const tag = tree.nodeTag(node);

    if (binaryMutation(tag)) |mutation| return addBinary(finder, node, mutation);

    if (tag == .bool_not) {
        const operand = finder.spanOf(tree.nodeData(node).node);
        if (isComptimeCode(finder.text(operand)) or finder.isKnown(operand)) return;
        return finder.add(.{ .span = finder.spanOf(node), .form = .negate, .kind = .negation, .left = operand });
    }

    if (tag == .identifier and !finder.loop_parts.contains(node)) {
        const span = finder.spanOf(node);
        const name = finder.text(span);
        const is_true = std.mem.eql(u8, name, "true");
        if (!is_true and !std.mem.eql(u8, name, "false")) return;
        const form: Form = if (is_true) .literal_true else .literal_false;
        return finder.add(.{ .span = span, .form = form, .kind = .boolean });
    }

    try addCondition(finder, node);
}

/// `if (c)` becomes `if (!c)`, unless another mutant already does that.
fn addCondition(finder: *Finder, node: Ast.Node.Index) !void {
    const tree = &finder.tree;
    const full = tree.fullIf(node) orelse return;
    if (full.payload_token != null or full.error_token != null) return;

    const condition = full.ast.cond_expr;
    const tag = tree.nodeTag(condition);
    if (tag == .bool_not or tag == .equal_equal or tag == .bang_equal) return;

    const span = finder.spanOf(condition);
    if (isComptimeCode(finder.text(span)) or finder.isKnown(span)) return;

    try finder.add(.{ .span = span, .depth = 0, .form = .condition, .kind = .condition, .left = span });
}

fn findSites(finder: *Finder) !void {
    const node_count = finder.tree.nodes.len;

    for (0..node_count) |i| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
        try addRegion(finder, node);
        try addConstants(finder, node);
        try findLoops(finder, node);
    }

    for (0..node_count) |i| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
        try addStatements(finder, node);
        try addExpression(finder, node);
    }

    std.mem.sort(Site, finder.sites.items, {}, Site.isBefore);
}

const Renderer = struct {
    arena: Allocator,
    source: []const u8,
    /// Sorted, so the sites that are in a site come after it.
    sites: []const Site,
    out: *Writer.Allocating,

    fn write(renderer: Renderer, bytes: []const u8) !void {
        try renderer.out.writer.writeAll(bytes);
    }

    fn print(renderer: Renderer, comptime format: []const u8, args: anytype) !void {
        try renderer.out.writer.print(format, args);
    }

    /// Writes `span` of the source, with the sites from `from` that are in it.
    fn render(renderer: Renderer, span: Span, from: usize) Writer.Error!void {
        var position = span.start;
        var i = from;
        while (i < renderer.sites.len and renderer.sites[i].span.start < span.end) : (i += 1) {
            const site = renderer.sites[i];
            if (site.span.start < position or site.span.end > span.end) continue;

            try renderer.write(renderer.source[position..site.span.start]);
            try renderer.renderSite(i);
            position = site.span.end;
        }

        try renderer.write(renderer.source[position..span.end]);
    }

    fn renderSite(renderer: Renderer, i: usize) Writer.Error!void {
        const site = renderer.sites[i];
        const start = renderer.out.written().len;

        try renderer.writeForm(site, i + 1);

        // Keep the line numbers: add the lines that the new form lost.
        const have = std.mem.countScalar(u8, renderer.out.written()[start..], '\n');
        const want = std.mem.countScalar(u8, renderer.source[site.span.start..site.span.end], '\n');
        try renderer.out.writer.splatByteAll('\n', want -| have);
    }

    fn writeForm(renderer: Renderer, site: Site, from: usize) Writer.Error!void {
        switch (site.form) {
            .literal_true, .literal_false => try renderer.print("mutate__m{d}()", .{site.id}),
            .negate => {
                try renderer.print("mutate__m{d}(", .{site.id});
                try renderer.render(site.left, from);
                try renderer.write(")");
            },
            .compare, .arithmetic => {
                try renderer.print("mutate__m{d}(", .{site.id});
                try renderer.render(site.left, from);
                try renderer.write(", ");
                try renderer.render(site.right, from);
                try renderer.write(")");
            },
            .logic_and, .logic_or => try renderer.writeLogic(site, from),
            .condition => {
                try renderer.write("((");
                try renderer.render(site.left, from);
                try renderer.print(") != mutate__on({d}))", .{site.id});
            },
            .skip => {
                try renderer.print("if (!mutate__on({d})) ", .{site.id});
                try renderer.render(site.left, from);
            },
            .compound => {
                // A call with a pointer, so the left side runs once.
                try renderer.print("mutate__m{d}(&", .{site.id});
                try renderer.render(site.left, from);
                try renderer.write(", ");
                try renderer.render(site.right, from);
                try renderer.write(")");
            },
        }
    }

    /// Only one branch runs, so each operand runs once, as before.
    fn writeLogic(renderer: Renderer, site: Site, from: usize) Writer.Error!void {
        const not = if (site.form == .logic_or) "!" else "";

        try renderer.write("(if (");
        try renderer.render(site.left, from);
        try renderer.print(") ({s}mutate__on({d}) or ", .{ not, site.id });
        try renderer.render(site.right, from);
        try renderer.print(") else ({s}mutate__on({d}) and ", .{ not, site.id });
        try renderer.writeFlat(site.right, from);
        try renderer.write("))");
    }

    /// A second copy of an operand, on one line so that the line numbers stay.
    fn writeFlat(renderer: Renderer, span: Span, from: usize) Writer.Error!void {
        var scratch: Writer.Allocating = .init(renderer.arena);
        var inner = renderer;
        inner.out = &scratch;
        inner.render(span, from) catch return error.WriteFailed;

        const bytes = scratch.written();
        std.mem.replaceScalar(u8, bytes, '\n', ' ');
        try renderer.write(bytes);
    }
};

// Each name starts with `mutate__`, so that no declaration of the file shadows it.
const runtime =
    \\inline fn mutate__on(comptime mutate__id: u32) bool {
    \\    return mutate__at(mutate__id, true);
    \\}
    \\/// `mutate__differs`: here the mutant gives a different value than the original.
    \\inline fn mutate__at(comptime mutate__id: u32, mutate__differs: bool) bool {
    \\    if (@inComptime()) return false;
    \\    return mutate__mark(mutate__id, mutate__differs);
    \\}
    \\// Not inline: a call at each mutant is much less code to compile than the body.
    \\fn mutate__mark(mutate__id: u32, mutate__differs: bool) bool {
    \\    const mutate__rt = @import("root").mutate_rt;
    \\    mutate__rt.hits[mutate__id] = 1;
    \\    if (mutate__differs) mutate__rt.differs[mutate__id] = 1;
    \\    return mutate__rt.active == mutate__id;
    \\}
    \\/// `a < b` and `a <= b` give different values only when `a` equals `b`.
    \\inline fn mutate__equal(mutate__a: anytype, mutate__b: anytype) bool {
    \\    return if (@TypeOf(mutate__a < mutate__b) == bool) mutate__a == mutate__b else true;
    \\}
    \\/// `a + b` and `a - b` are the same when `b` is zero. A float `a` of zero can
    \\/// differ in its sign.
    \\inline fn mutate__adds(mutate__a: anytype, mutate__b: anytype) bool {
    \\    return switch (@typeInfo(@TypeOf(mutate__a))) {
    \\        .int, .comptime_int, .pointer => mutate__b != 0,
    \\        .float, .comptime_float => mutate__b != 0 or mutate__a == 0,
    \\        else => true,
    \\    };
    \\}
    \\fn mutate__Rhs(comptime mutate__T: type) type {
    \\    return if (@typeInfo(mutate__T) == .pointer) usize else mutate__T;
    \\}
    \\
;

/// One line for each helper, so that a compile error line names its mutant.
fn writeHelper(out: *Writer, site: Site) !bool {
    const id = site.id;
    const m = site.mutated;
    const o = site.operator;
    const a = "mutate__a";
    const b = "mutate__b";

    // A boundary or an arithmetic mutant records whether it changes a value.
    switch (site.form) {
        .compare => {
            try out.print("inline fn mutate__m{d}({s}: anytype, {s}: anytype) @TypeOf({s} {s} {s}) ", .{ id, a, b, a, o, b });
            try out.print("{{ return if (", .{});
            if (site.kind == .boundary) {
                try out.print("mutate__at({d}, mutate__equal({s}, {s}))", .{ id, a, b });
            } else try out.print("mutate__on({d})", .{id});
            try out.print(") {s} {s} {s} else {s} {s} {s}; }}\n", .{ a, m, b, a, o, b });
        },
        .arithmetic => {
            try out.print("inline fn mutate__m{d}({s}: anytype, {s}: anytype) @TypeOf({s} {s} {s}) ", .{ id, a, b, a, o, b });
            try out.print("{{ const mutate__T = @TypeOf({s} {s} {s}); ", .{ a, o, b });
            try out.print("if (mutate__T == comptime_int or mutate__T == comptime_float) return {s} {s} {s}; ", .{ a, o, b });
            try out.print("return if (mutate__at({d}, mutate__adds({s}, {s}))) {s} {s} {s} else {s} {s} {s}; }}\n", .{
                id, a, b, a, m, b, a, o, b,
            });
        },
        .negate => try out.print("inline fn mutate__m{d}({s}: anytype) @TypeOf(!{s}) " ++
            "{{ return if (mutate__on({d})) {s} else !{s}; }}\n", .{ id, a, a, id, a, a }),
        .literal_true => try out.print("inline fn mutate__m{d}() bool {{ return !mutate__on({d}); }}\n", .{ id, id }),
        .literal_false => try out.print("inline fn mutate__m{d}() bool {{ return mutate__on({d}); }}\n", .{ id, id }),
        .compound => {
            try out.print("inline fn mutate__m{d}({s}: anytype, {s}: mutate__Rhs(@TypeOf({s}.*))) void ", .{ id, a, b, a });
            try out.print("{{ if (mutate__at({d}, mutate__adds({s}.*, {s}))) {s}.* {s} {s} else {s}.* {s} {s}; }}\n", .{
                id, a, b, a, m, b, a, o, b,
            });
        },
        .logic_and, .logic_or, .condition, .skip => return false,
    }

    return true;
}

/// The line starts of `source`, to turn a byte offset into a line number.
fn lineStarts(arena: Allocator, source: []const u8) ![]const u32 {
    var starts: std.ArrayList(u32) = .empty;
    try starts.append(arena, 0);
    for (source, 0..) |byte, i| {
        if (byte == '\n') try starts.append(arena, @intCast(i + 1));
    }

    return starts.items;
}

fn lineIndex(starts: []const u32, offset: u32) usize {
    const after = std.sort.upperBound(u32, starts, offset, orderOffset);
    return after - 1;
}

fn orderOffset(offset: u32, start: u32) std.math.Order {
    return std.math.order(offset, start);
}

fn describe(arena: Allocator, finder: *const Finder, starts: []const u32, site: Site) !Mutant {
    const line = lineIndex(starts, site.span.start);
    const rest = finder.tree.source[starts[line]..];
    const line_end = std.mem.findScalar(u8, rest, '\n') orelse rest.len;
    const first = finder.text(site.span);

    const before: []const u8, const after: []const u8 = switch (site.form) {
        .compare, .arithmetic, .logic_and, .logic_or, .compound => .{ site.operator, site.mutated },
        .negate => .{ "!", "" },
        .literal_true => .{ "true", "false" },
        .literal_false => .{ "false", "true" },
        .condition => .{ first, try std.fmt.allocPrint(arena, "!({s})", .{first}) },
        .skip => .{ first, "(removed)" },
    };
    // Reports are one line for each mutant.
    const cut = std.mem.findScalar(u8, before, '\n') orelse before.len;
    const cut_after = std.mem.findScalar(u8, after, '\n') orelse after.len;

    return .{
        .id = site.id,
        .kind = site.kind,
        .line = @intCast(line + 1),
        .line_last = @intCast(lineIndex(starts, site.span.end) + 1),
        .column = site.span.start - starts[line] + 1,
        .before = before[0..cut],
        .after = after[0..cut_after],
        .line_text = std.mem.trim(u8, rest[0..line_end], " "),
        .constant = site.constant,
    };
}

/// Makes the mutated copy of `source`. IDs start at `first_id`. A mutant in
/// `skipped` is not in the copy.
pub fn generate(
    arena: Allocator,
    source: [:0]const u8,
    first_id: u32,
    skipped: *const Ids,
) !Generated {
    var finder: Finder = .{ .arena = arena, .tree = try Ast.parse(arena, source, .{ .mode = .zig }) };
    if (finder.tree.errors.len > 0) return error.ParseFailed;
    try findSites(&finder);

    const starts = try lineStarts(arena, source);
    var kept: std.ArrayList(Site) = .empty;
    var mutants: std.ArrayList(Mutant) = .empty;
    for (finder.sites.items, 0..) |*site, i| {
        site.id = first_id + @as(u32, @intCast(i));
        if (skipped.contains(site.id)) continue;
        try kept.append(arena, site.*);
        try mutants.append(arena, try describe(arena, &finder, starts, site.*));
    }

    var functions: std.ArrayList(Lines) = .empty;
    for (finder.regions.items) |region| {
        if (!region.runs) continue;
        try functions.append(arena, .{
            .first = @intCast(lineIndex(starts, region.span.start) + 1),
            .last = @intCast(lineIndex(starts, region.span.end) + 1),
        });
    }

    var out: Writer.Allocating = .init(arena);
    const renderer: Renderer = .{ .arena = arena, .source = source, .sites = kept.items, .out = &out };
    try renderer.render(.{ .start = 0, .end = @intCast(source.len) }, 0);

    var helper_ids: std.ArrayList(u32) = .empty;
    var helper_line: u32 = 0;
    if (kept.items.len > 0) {
        try out.writer.print("\n\n{s}", .{runtime});
        helper_line = @intCast(std.mem.countScalar(u8, out.written(), '\n') + 1);
        for (kept.items) |site| {
            if (try writeHelper(&out.writer, site)) try helper_ids.append(arena, site.id);
        }
    }

    return .{
        .source = out.written(),
        .mutants = mutants.items,
        .functions = functions.items,
        .id_count = @intCast(finder.sites.items.len),
        .helper_line = helper_line,
        .helper_ids = helper_ids.items,
    };
}

/// The source with only mutant `id`, as a plain text change. It shares no code with
/// `generate`, so it can check the shared build. IDs start at `first_id`.
pub fn applyAlone(arena: Allocator, source: [:0]const u8, first_id: u32, id: u32) ![:0]const u8 {
    var finder: Finder = .{ .arena = arena, .tree = try Ast.parse(arena, source, .{ .mode = .zig }) };
    try findSites(&finder);

    const site = finder.sites.items[id - first_id];
    const span = site.span;
    const changed = switch (site.form) {
        // Parentheses keep the tree. `a or b` in `a or b or c` must not bind again.
        .compare, .arithmetic, .logic_and, .logic_or => try std.fmt.allocPrint(arena, "(({s}) {s} ({s}))", .{
            finder.text(site.left), site.mutated, finder.text(site.right),
        }),
        .compound => compound: {
            const gap = source[site.left.end..site.right.start];
            const at = site.left.end + (std.mem.find(u8, gap, site.operator) orelse return error.NoOperator);
            break :compound try std.mem.concat(arena, u8, &.{
                source[span.start..at], site.mutated, source[at + site.operator.len .. span.end],
            });
        },
        .negate => try std.fmt.allocPrint(arena, "({s})", .{finder.text(site.left)}),
        .literal_true => "false",
        .literal_false => "true",
        .condition => try std.fmt.allocPrint(arena, "!({s})", .{finder.text(span)}),
        // Elsewhere than in a block, `if (false) a += b` does not parse.
        .skip => if (site.in_block)
            try std.fmt.allocPrint(arena, "if (false) {s}", .{finder.text(span)})
        else
            try std.fmt.allocPrint(arena, "if (false) {{ {s}; }}", .{finder.text(span)}),
    };

    return std.mem.concatWithSentinel(arena, u8, &.{ source[0..span.start], changed, source[span.end..] }, 0);
}
