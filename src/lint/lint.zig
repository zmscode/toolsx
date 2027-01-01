//! Checks Zig source against the rules in the `.lint` section of `toolsx.zon`.
//! See lint.md.
//!
//! `toolsx lint` calls `run`. Paths replace the config's `include` list. The
//! `--default` paths apply when there is no other list.
//!
//! It reads syntax only and knows no types. It exits 1 when a rule with level
//! `.reject` is broken or a file does not parse.
//!
//! Findings of level `.log` are not printed. They go to `log_path`, which each run
//! replaces: as a ZON list when it ends in `.zon`, else one line each.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Ast = std.zig.Ast;
const Token = std.zig.Token;
const zon = @import("stdx").zon;
const project = @import("../project.zig");
const style = @import("../style.zig");

/// What happens to a finding.
pub const Level = enum {
    /// It is not checked.
    allow,
    /// It is printed.
    warn,
    /// It is printed, and the check fails.
    reject,
    /// It goes to the log file.
    log,
};

pub const Rules = struct {
    formatting: struct { level: Level = .allow } = .{},
    long_functions: struct { level: Level = .allow, line_count_max: u32 = 60 } = .{},
    abbreviations: struct { level: Level = .allow, banned_names: []const []const u8 = &.{} } = .{},
    debug_print: struct { level: Level = .allow } = .{},
    if_chains: struct { level: Level = .allow, branch_count_max: u32 = 3 } = .{},
    switch_else: struct { level: Level = .allow } = .{},
    minmax_prefix: struct { level: Level = .allow } = .{},
    unbounded_loops: struct { level: Level = .allow } = .{},
    index_names: struct { level: Level = .allow } = .{},
};

pub const Rule = std.meta.FieldEnum(Rules);

/// The rules of a project whose config gives none.
pub const default_rules: Rules = .{
    .formatting = .{ .level = .reject },
    .long_functions = .{ .level = .reject },
    .abbreviations = .{ .level = .warn, .banned_names = &.{ "arr", "tmp", "temp" } },
    .debug_print = .{ .level = .reject },
    .if_chains = .{ .level = .reject },
    .switch_else = .{ .level = .reject },
    .minmax_prefix = .{ .level = .warn },
};

/// The `.lint` section of `toolsx.zon`.
pub const Config = struct {
    /// The paths to check. Empty means the `--default` paths.
    included_paths: []const []const u8 = &.{},
    /// Check `build.zig` also, when no path names it.
    lint_build_file: bool = false,
    /// The file for the findings of level `.log`.
    log_file_path: []const u8 = "zig-out/lint.log",
    /// Null means `default_rules`. In a list of rules, a rule that is left out is `.allow`.
    rules: ?Rules = null,
};

/// The settings that `check` can change. Null keeps the value of `.lint`.
pub const Override = struct {
    included_paths: ?[]const []const u8 = null,
    lint_build_file: ?bool = null,
    log_file_path: ?[]const u8 = null,
    /// Replaces the whole list of rules.
    rules: ?Rules = null,
};

const Finding = struct {
    start: u32,
    line: usize,
    column: usize,
    rule: Rule,
    level: Level,
    message: []const u8,

    fn isBefore(_: void, a: Finding, b: Finding) bool {
        return a.start < b.start;
    }
};

pub const Tally = struct {
    file_count: u32 = 0,
    error_count: u32 = 0,
    warning_count: u32 = 0,
    logged_count: u32 = 0,
    by_rule: std.EnumArray(Rule, u32) = .initFill(0),
};

/// A finding of level `.log`, as it goes to the log file.
pub const Logged = struct {
    path: []const u8,
    line: usize,
    column: usize,
    rule: Rule,
    message: []const u8,
};

/// Where findings go: `terminal` for `.warn` and `.reject`, `logged` for `.log`.
/// What `logged` holds is copied into `arena`.
pub const Report = struct {
    terminal: *std.Io.Writer,
    arena: Allocator,
    logged: *std.ArrayList(Logged),
    /// The colour mode of `terminal`.
    mode: std.Io.Terminal.Mode = .no_color,

    fn write(report: Report, path: []const u8, finding: Finding) !void {
        const severity = switch (finding.level) {
            .allow => return,
            .warn => "warning",
            .reject => "error",
            .log => return report.keep(path, finding),
        };

        const role: style.Role = if (finding.level == .warn) .warning else .failure;
        const terminal: std.Io.Terminal = .{ .writer = report.terminal, .mode = report.mode };
        try style.print(terminal, .place, "{s}:{d}:{d}:", .{ path, finding.line, finding.column });
        try report.terminal.writeByte(' ');
        try style.print(terminal, role, "{s}:", .{severity});
        try report.terminal.print(" {s} ", .{finding.message});
        try style.print(terminal, .note, "[{t}]", .{finding.rule});
        try report.terminal.writeByte('\n');
    }

    fn keep(report: Report, path: []const u8, finding: Finding) !void {
        try report.logged.append(report.arena, .{
            .path = try report.arena.dupe(u8, path),
            .line = finding.line,
            .column = finding.column,
            .rule = finding.rule,
            .message = try report.arena.dupe(u8, finding.message),
        });
    }
};

/// One parsed file and what was found in it. Everything lives in `arena`.
const File = struct {
    arena: Allocator,
    tree: Ast,
    rules: Rules,
    findings: std.ArrayList(Finding) = .empty,

    fn report(
        file: *File,
        token: Ast.TokenIndex,
        rule: Rule,
        comptime message: []const u8,
        args: anytype,
    ) !void {
        const level = switch (rule) {
            inline else => |tag| @field(file.rules, @tagName(tag)).level,
        };
        if (level == .allow) return;

        const start = file.tree.tokenStart(token);
        const at = file.tree.tokenLocation(0, token);
        if (isAllowed(file.tree.source, at.line_start, "// lint:allow ", @tagName(rule))) return;

        try file.findings.append(file.arena, .{
            .start = start,
            .line = at.line + 1,
            .column = at.column + 1,
            .rule = rule,
            .level = level,
            .message = try std.fmt.allocPrint(file.arena, message, args),
        });
    }

    fn text(file: *const File, token: Ast.TokenIndex) []const u8 {
        return file.tree.tokenSlice(token);
    }
};

/// True when this line or the one above has `<marker><rule>: <reason>`.
pub fn isAllowed(
    /// The text of the file.
    source: []const u8,
    /// The offset of the first byte of the line.
    line_start: usize,
    /// The start of the comment, such as "// lint:allow ".
    marker: []const u8,
    /// The name of the rule.
    rule: []const u8,
) bool {
    const above_start = if (line_start == 0)
        0
    else if (std.mem.findScalarLast(u8, source[0 .. line_start - 1], '\n')) |newline|
        newline + 1
    else
        0;
    const line_end = std.mem.findScalarPos(u8, source, line_start, '\n') orelse source.len;

    var lines = std.mem.splitScalar(u8, source[above_start..line_end], '\n');
    while (lines.next()) |line| {
        const at = std.mem.find(u8, line, marker) orelse continue;
        const rest = line[at + marker.len ..];
        const colon = std.mem.findScalar(u8, rest, ':') orelse continue;
        const has_reason = std.mem.trim(u8, rest[colon + 1 ..], " \r").len > 0;

        if (has_reason and std.mem.eql(u8, rest[0..colon], rule)) return true;
    }

    return false;
}

fn checkNodes(file: *File) !void {
    const tree = &file.tree;

    // An `if` in an `else` branch belongs to the chain of the first `if`.
    const is_else_if = try file.arena.alloc(bool, tree.nodes.len);
    @memset(is_else_if, false);

    for (0..tree.nodes.len) |node_index| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(node_index));
        const full_if = tree.fullIf(node) orelse continue;
        const else_node = full_if.ast.else_expr.unwrap() orelse continue;
        is_else_if[@backingInt(else_node)] = true;
    }

    for (0..tree.nodes.len) |node_index| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(node_index));

        if (tree.nodeTag(node) == .fn_decl) try checkFunction(file, node);
        if (!is_else_if[node_index]) try checkIfChain(file, node);
        if (tree.fullSwitch(node)) |full_switch| try checkSwitch(file, full_switch);
        if (tree.fullWhile(node)) |full_while| try checkWhile(file, full_while);
        if (tree.fullFor(node)) |full_for| try checkFor(file, full_for);
    }
}

fn checkFunction(file: *File, node: Ast.Node.Index) !void {
    const tree = &file.tree;
    var buffer: [1]Ast.Node.Index = undefined;
    const proto = tree.fullFnProto(&buffer, node).?;

    // A function that returns a type is a container, not a procedure.
    if (proto.ast.return_type.unwrap()) |return_type| {
        if (std.mem.eql(u8, file.text(tree.firstToken(return_type)), "type")) return;
    }

    const first_line = tree.tokenLocation(0, tree.firstToken(node)).line;
    const last_line = tree.tokenLocation(0, tree.lastToken(node)).line;
    const line_count = last_line - first_line + 1;
    const line_count_max = file.rules.long_functions.line_count_max;
    if (line_count <= line_count_max) return;

    const name = proto.name_token.?;
    try file.report(name, .long_functions, "function '{s}' is {d} lines, the limit is {d}", .{
        file.text(name), line_count, line_count_max,
    });
}

fn checkIfChain(file: *File, node: Ast.Node.Index) !void {
    const tree = &file.tree;
    const head = tree.fullIf(node) orelse return;

    var branch_count: u32 = 1;
    var maybe_else = head.ast.else_expr.unwrap();
    while (maybe_else) |else_node| {
        branch_count += 1;
        const next = tree.fullIf(else_node) orelse break;
        maybe_else = next.ast.else_expr.unwrap();
    }

    const branch_count_max = file.rules.if_chains.branch_count_max;
    if (branch_count <= branch_count_max) return;

    try file.report(head.ast.if_token, .if_chains, "if chain has {d} branches, the limit is {d}", .{
        branch_count, branch_count_max,
    });
}

/// Without types, a switch is known to be on an enum or tagged union only when
/// every other prong is a `.tag`. Switches on integers and errors pass.
fn checkSwitch(file: *File, full_switch: Ast.full.Switch) !void {
    const tree = &file.tree;
    var else_token: ?Ast.TokenIndex = null;

    for (full_switch.ast.cases) |case_node| {
        const case = tree.fullSwitchCase(case_node).?;

        if (case.ast.values.len == 0) {
            // `inline else` compiles each tag, so a new tag is not silently lumped in.
            if (case.inline_token != null) return;
            else_token = tree.firstToken(case_node);
        }

        for (case.ast.values) |value| {
            if (tree.nodeTag(value) != .enum_literal) return;
            // `_` marks a non-exhaustive enum, which needs its `else`.
            if (std.mem.eql(u8, file.text(tree.firstToken(value)), "_")) return;
        }
    }

    const token = else_token orelse return;
    try file.report(token, .switch_else, "'else' hides new tags: list them", .{});
}

fn checkWhile(file: *File, full_while: Ast.full.While) !void {
    const condition = file.tree.firstToken(full_while.ast.cond_expr);
    if (!std.mem.eql(u8, file.text(condition), "true")) return;

    try file.report(full_while.ast.while_token, .unbounded_loops, "'while (true)' has no bound", .{});
}

/// The capture of a range is an index, so it must not be named as a count or size.
fn checkFor(file: *File, full_for: Ast.full.For) !void {
    const tree = &file.tree;
    var token = full_for.payload_token;

    for (full_for.ast.inputs) |input| {
        if (tree.tokenTag(token) == .asterisk) token += 1;

        if (tree.nodeTag(input) == .for_range) {
            const name = file.text(token);
            if (isCountName(name)) {
                try file.report(token, .index_names, "'{s}' is an index, not a count or size", .{name});
            }
        }

        // Skip the name and the comma or closing pipe.
        token += 2;
    }
}

fn isCountName(name: []const u8) bool {
    for ([_][]const u8{ "count", "size" }) |word| {
        if (std.mem.eql(u8, name, word)) return true;
        if (!std.mem.endsWith(u8, name, word)) continue;
        if (name[name.len - word.len - 1] == '_') return true;
    }

    return false;
}

fn checkTokens(file: *File) !void {
    const tags = file.tree.tokens.items(.tag);
    const test_ranges = try testRanges(file);

    for (tags, 0..) |tag, i| {
        if (tag != .identifier) continue;

        const token: Ast.TokenIndex = @intCast(i);
        if (isDeclaration(tags, i)) try checkName(file, token);
        try checkMember(file, token, test_ranges);
    }
}

fn checkName(file: *File, token: Ast.TokenIndex) !void {
    const name = file.text(token);

    for (file.rules.abbreviations.banned_names) |banned| {
        if (!std.mem.eql(u8, name, banned)) continue;

        try file.report(token, .abbreviations, "name '{s}' says nothing about its use", .{name});
    }

    for ([_][]const u8{ "min_", "max_" }) |prefix| {
        if (!std.mem.startsWith(u8, name, prefix)) continue;

        try file.report(token, .minmax_prefix, "'{s}': put '{s}' last, as in '{s}_{s}'", .{
            name, prefix[0..3], name[prefix.len..], prefix[0..3],
        });
    }
}

/// A name after a dot: `std.debug.print`, `.unlimited`.
fn checkMember(file: *File, token: Ast.TokenIndex, test_ranges: []const [2]Ast.TokenIndex) !void {
    if (token == 0 or file.tree.tokenTag(token - 1) != .period) return;

    const name = file.text(token);

    if (std.mem.eql(u8, name, "unlimited")) {
        try file.report(token, .unbounded_loops, "'.unlimited' sets no bound", .{});
    }

    if (!std.mem.eql(u8, name, "print")) return;
    if (token < 2 or !std.mem.eql(u8, file.text(token - 2), "debug")) return;

    for (test_ranges) |range| {
        if (token >= range[0] and token <= range[1]) return;
    }

    try file.report(token, .debug_print, "std.debug.print outside a test: use std.log or a writer", .{});
}

/// The first and last token of each test block.
fn testRanges(file: *File) ![]const [2]Ast.TokenIndex {
    const tree = &file.tree;
    var ranges: std.ArrayList([2]Ast.TokenIndex) = .empty;

    for (0..tree.nodes.len) |node_index| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(node_index));
        if (tree.nodeTag(node) != .test_decl) continue;

        try ranges.append(file.arena, .{ tree.firstToken(node), tree.lastToken(node) });
    }

    return ranges.items;
}

/// True where a name is introduced, not where it is used.
fn isDeclaration(tags: []const Token.Tag, i: usize) bool {
    if (i < 1 or i + 1 >= tags.len) return false;

    const previous = tags[i - 1];
    const next = tags[i + 1];

    if (previous == .keyword_const or previous == .keyword_var) return true;
    if (previous == .keyword_fn) return true;
    // A parameter or field: a name and a colon at the start of a list item.
    if (next == .colon) return switch (previous) {
        .l_paren, .comma, .l_brace, .doc_comment, .keyword_comptime, .keyword_noalias => true,
        // lint:allow switch_else: Token.Tag has over a hundred tags
        else => false,
    };
    // A later capture: `|a, x|` or `|a, *x|`.
    if (next == .pipe and previous == .comma) return true;
    if (next == .pipe and previous == .asterisk and i >= 2 and tags[i - 2] == .comma) return true;

    // A first capture. Only an opening pipe counts, so that the name after
    // `|value|` is not taken for a capture.
    const pipe = if (previous == .asterisk and i >= 2) i - 2 else i - 1;
    if (pipe == 0 or tags[pipe] != .pipe) return false;

    return switch (tags[pipe - 1]) {
        .r_paren, .keyword_else, .keyword_catch, .keyword_errdefer => true,
        .equal_angle_bracket_right => true,
        // lint:allow switch_else: Token.Tag has over a hundred tags
        else => false,
    };
}

/// Compares the file with what `zig fmt` writes. The finding is on the first line
/// that differs.
fn checkFormat(file: *File) !void {
    const level = file.rules.formatting.level;
    if (level == .allow) return;
    const rendered = try file.tree.renderAlloc(file.arena);
    const same = std.mem.findDiff(u8, file.tree.source, rendered) orelse return;

    try file.findings.append(file.arena, .{
        .start = @intCast(same),
        .line = std.mem.countScalar(u8, file.tree.source[0..same], '\n') + 1,
        .column = 1,
        .rule = .formatting,
        .level = level,
        .message = "not in the format of `zig fmt`, which changes the file from here",
    });
}

pub fn lintSource(
    arena: Allocator,
    rules: Rules,
    path: []const u8,
    source: [:0]const u8,
    tally: *Tally,
    report: Report,
) !void {
    const out = report.terminal;
    var file: File = .{
        .arena = arena,
        .tree = try Ast.parse(arena, source, .{ .mode = .zig }),
        .rules = rules,
    };
    tally.file_count += 1;

    if (file.tree.errors.len > 0) {
        tally.error_count += 1;
        const first = file.tree.errors[0];
        const at = file.tree.tokenLocation(0, first.token);

        const terminal: std.Io.Terminal = .{ .writer = out, .mode = report.mode };
        try style.print(terminal, .place, "{s}:{d}:{d}:", .{ path, at.line + 1, at.column + 1 });
        try out.writeByte(' ');
        try style.print(terminal, .failure, "error:", .{});
        try out.writeAll(" not checked, does not parse: ");
        try file.tree.renderError(first, out);
        try out.writeByte('\n');
        return;
    }

    try checkNodes(&file);
    try checkTokens(&file);
    try checkFormat(&file);
    std.mem.sort(Finding, file.findings.items, {}, Finding.isBefore);

    for (file.findings.items) |finding| {
        switch (finding.level) {
            .allow => {},
            .warn => tally.warning_count += 1,
            .reject => tally.error_count += 1,
            .log => tally.logged_count += 1,
        }
        tally.by_rule.getPtr(finding.rule).* += 1;
        try report.write(path, finding);
    }
}

const build_file = "build.zig";

fn isBuildFile(path: []const u8) bool {
    return std.mem.eql(u8, std.mem.cutPrefix(u8, path, "./") orelse path, build_file);
}

/// The `.zig` files of `include`, each one time, sorted, so that the output is the same on each run.
pub fn collectPaths(
    arena: Allocator,
    io: std.Io,
    include: []const []const u8,
    exclude: []const []const u8,
) ![]const []const u8 {
    var paths: std.ArrayList([]const u8) = .empty;

    for (include) |entry_path| {
        if (std.mem.endsWith(u8, entry_path, ".zig")) {
            if (!project.isExcluded(entry_path, exclude)) try paths.append(arena, entry_path);
            continue;
        }

        const stat = std.Io.Dir.cwd().statFile(io, entry_path, .{}) catch |err| {
            std.log.err("cannot check {s}: {t}", .{ entry_path, err });

            return error.Reported;
        };
        if (stat.kind != .directory) {
            std.log.warn("{s} is not a .zig file, so it is not checked", .{entry_path});
            continue;
        }

        var dir = try std.Io.Dir.cwd().openDir(io, entry_path, .{ .iterate = true });
        defer dir.close(io);
        var walker = try dir.walk(arena);
        defer walker.deinit();

        const base = std.mem.trimEnd(u8, entry_path, "/");
        const is_root = std.mem.eql(u8, base, ".");
        while (try walker.next(io)) |entry| {
            if (entry.kind != .file or !std.mem.endsWith(u8, entry.path, ".zig")) continue;

            const path = if (is_root)
                try arena.dupe(u8, entry.path)
            else
                try std.fmt.allocPrint(arena, "{s}/{s}", .{ base, entry.path });
            if (!project.isExcluded(path, exclude)) try paths.append(arena, path);
        }
    }

    std.mem.sort([]const u8, paths.items, {}, isPathBefore);
    var count: usize = 0;
    for (paths.items) |path| {
        if (count > 0 and std.mem.eql(u8, paths.items[count - 1], path)) continue;
        paths.items[count] = path;
        count += 1;
    }

    return paths.items[0..count];
}

/// The entries of a package's `.paths` that can hold Zig source. An empty entry is
/// the whole package.
pub fn sourceEntries(
    /// Owns the result.
    arena: Allocator,
    /// Looks at each entry.
    io: std.Io,
    /// The `.paths` of the manifest.
    entries: []const []const u8,
) ![]const []const u8 {
    var found: std.ArrayList([]const u8) = .empty;

    for (entries) |entry| {
        const path = if (entry.len == 0) "." else entry;
        if (!std.mem.endsWith(u8, path, ".zig")) {
            const stat = try std.Io.Dir.cwd().statFile(io, path, .{});
            if (stat.kind != .directory) continue;
        }
        try found.append(arena, path);
    }

    return found.items;
}

fn isPathBefore(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}

fn readSource(arena: Allocator, io: std.Io, path: []const u8) ![:0]const u8 {
    const bytes_max: std.Io.Limit = .limited(16 * 1024 * 1024);

    return std.Io.Dir.cwd().readFileAllocOptions(io, path, arena, bytes_max, .of(u8), 0);
}

fn writeSummary(tally: Tally, terminal: std.Io.Terminal) !void {
    const out = terminal.writer;
    const errors: style.Role = if (tally.error_count > 0) .failure else .success;
    const warnings: style.Role = if (tally.warning_count > 0) .warning else .success;
    try out.print("files: {d}, ", .{tally.file_count});
    try style.print(terminal, errors, "errors: {d}", .{tally.error_count});
    try out.writeAll(", ");
    try style.print(terminal, warnings, "warnings: {d}", .{tally.warning_count});
    try out.writeByte('\n');

    for (std.enums.values(Rule)) |rule| {
        const finding_count = tally.by_rule.get(rule);
        if (finding_count > 0) try out.print("  {t}: {d}\n", .{ rule, finding_count });
    }
}

/// True when a rule has level `.log`, so that the log file is to be written.
fn usesLog(rules: Rules) bool {
    inline for (comptime std.enums.values(Rule)) |rule| {
        if (@field(rules, @tagName(rule)).level == .log) return true;
    }

    return false;
}

/// A ZON list when `log_path` ends in `.zon`, else one line for each finding.
fn writeLogFile(gpa: Allocator, io: std.Io, path: []const u8, logged: []const Logged) !void {
    if (std.mem.endsWith(u8, path, ".zon")) return zon.write(gpa, io, .cwd(), path, logged);

    var lines: std.Io.Writer.Allocating = .init(gpa);
    defer lines.deinit();
    for (logged) |finding| {
        try lines.writer.print("{s}:{d}:{d}: {s} [{t}]\n", .{
            finding.path, finding.line, finding.column, finding.message, finding.rule,
        });
    }
    try zon.writeBytes(io, .cwd(), path, lines.written());
}

/// What to check: the paths of the command line, else `included_paths` of the
/// config, else the `--default` paths without `build.zig`. `lint_build_file` adds
/// `build.zig` to the last two.
fn chooseIncluded(
    arena: Allocator,
    io: std.Io,
    args: []const [:0]const u8,
    config: Config,
) ![]const []const u8 {
    var given: std.ArrayList([]const u8) = .empty;
    var defaults: std.ArrayList([]const u8) = .empty;
    var index: usize = 0;
    while (index < args.len) : (index += 1) {
        if (!std.mem.eql(u8, args[index], "--default")) {
            try given.append(arena, args[index]);
            continue;
        }
        index += 1;
        if (index == args.len) std.process.fatal("--default needs a path", .{});
        try defaults.append(arena, args[index]);
    }

    if (given.items.len > 0) return given.items;
    var chosen: std.ArrayList([]const u8) = .empty;
    if (config.included_paths.len > 0) {
        try chosen.appendSlice(arena, config.included_paths);
    } else {
        for (try sourceEntries(arena, io, defaults.items)) |path| {
            if (!isBuildFile(path)) try chosen.append(arena, path);
        }
    }
    if (config.lint_build_file) {
        const exists = if (std.Io.Dir.cwd().access(io, build_file, .{})) |_| true else |_| false;
        if (exists) try chosen.append(arena, build_file);
    }

    return chosen.items;
}

/// True when the arguments name a path to check.
fn givesPaths(args: []const [:0]const u8) bool {
    var index: usize = 0;
    while (index < args.len) : (index += 1) {
        if (!std.mem.eql(u8, args[index], "--default")) return true;
        index += 1;
    }

    return false;
}

/// True when `build.zig` is there, and no rule has checked its format yet.
fn needsFormatCheck(io: std.Io, rules: Rules, checked: []const []const u8, excluded: []const []const u8) bool {
    if (rules.formatting.level == .allow or project.isExcluded(build_file, excluded)) return false;
    for (checked) |path| {
        if (isBuildFile(path)) return false;
    }
    std.Io.Dir.cwd().access(io, build_file, .{}) catch return false;

    return true;
}

/// Checks the source. Each of `args` is a path to check, or `--default` and a path.
pub fn run(
    /// The process.
    init: std.process.Init,
    /// The `.lint` section of the config.
    config: Config,
    /// The paths that the project excludes.
    excluded: []const []const u8,
    /// The paths.
    args: []const [:0]const u8,
    /// The colour mode of the output.
    mode: std.Io.Terminal.Mode,
) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;

    const rules = config.rules orelse default_rules;
    const include = try chooseIncluded(arena, io, args, config);
    const paths = try collectPaths(arena, io, include, excluded);

    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(io, &buffer);
    const out = &stdout.interface;

    var logged: std.ArrayList(Logged) = .empty;
    const report: Report = .{ .terminal = out, .arena = arena, .logged = &logged, .mode = mode };

    var tally: Tally = .{};
    var file_arena: std.heap.ArenaAllocator = .init(init.gpa);
    defer file_arena.deinit();

    for (paths) |path| {
        _ = file_arena.reset(.retain_capacity);
        const source = try readSource(file_arena.allocator(), io, path);
        try lintSource(file_arena.allocator(), rules, path, source, &tally, report);
    }
    // The other rules can leave out `build.zig`, but it has a format too.
    if (!givesPaths(args) and needsFormatCheck(io, rules, paths, excluded)) {
        const source = try readSource(arena, io, build_file);
        const only: Rules = .{ .formatting = rules.formatting };
        try lintSource(arena, only, build_file, source, &tally, report);
    }

    if (usesLog(rules)) try writeLogFile(init.gpa, io, config.log_file_path, logged.items);
    try writeSummary(tally, .{ .writer = out, .mode = mode });
    if (tally.logged_count > 0) {
        try out.print("logged: {d}, see {s}\n", .{ tally.logged_count, config.log_file_path });
    }
    try out.flush();

    return @intFromBool(tally.error_count > 0);
}

test {
    _ = @import("tests/lint_test.zig");
}
