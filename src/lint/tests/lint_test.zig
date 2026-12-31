const std = @import("std");
const lint = @import("../lint.zig");

const testing = std.testing;
const Logged = lint.Logged;
const Report = lint.Report;
const Rule = lint.Rule;
const Rules = lint.Rules;
const Tally = lint.Tally;
const lintSource = lint.lintSource;

const every_rule: Rules = .{
    .long_functions = .{
        .level = .reject,
        .line_count_max = 3,
    },
    .abbreviations = .{
        .level = .reject,
        .banned_names = &.{ "arr", "tmp" },
    },
    .debug_print = .{
        .level = .reject,
    },
    .if_chains = .{
        .level = .reject,
    },
    .switch_else = .{
        .level = .reject,
    },
    .minmax_prefix = .{
        .level = .reject,
    },
    .unbounded_loops = .{
        .level = .reject,
    },
    .index_names = .{
        .level = .reject,
    },
};

fn expectCount(rule: Rule, expected: u32, source: [:0]const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var output: std.Io.Writer.Allocating = .init(arena.allocator());
    var tally: Tally = .{};

    var logged: std.ArrayList(Logged) = .empty;
    const report: Report = .{
        .terminal = &output.writer,
        .arena = arena.allocator(),
        .logged = &logged,
    };

    try lintSource(arena.allocator(), every_rule, "case.zig", source, &tally, report);

    // lint:allow debug_print: shows the failing case of a test
    errdefer std.debug.print("source:\n{s}\noutput:\n{s}", .{ source, output.written() });
    try testing.expectEqual(expected, tally.by_rule.get(rule));
}

test "long_functions counts lines and skips type functions" {
    try expectCount(.long_functions, 0, "fn a() void {\n    b();\n}");
    try expectCount(.long_functions, 1, "fn a() void {\n    b();\n    b();\n}");
    try expectCount(.long_functions, 0, "fn A() type {\n    const B = u8;\n\n    return B;\n}");
}

test "abbreviations are reported where declared, once" {
    try expectCount(.abbreviations, 1, "const tmp = 1;\nconst b = tmp + tmp;");
    try expectCount(.abbreviations, 1, "fn a(arr: []u8) void {}");
    try expectCount(.abbreviations, 2, "fn a() void { for (b, 0..) |*arr, tmp| {} }");
    try expectCount(.abbreviations, 0, "fn a() void { for (b) |c| tmp += c; }");
    try expectCount(.abbreviations, 0, "const tmp_dir = 1;");
}

test "debug_print passes inside a test" {
    try expectCount(.debug_print, 1, "fn a() void { std.debug.print(\"\", .{}); }");
    try expectCount(.debug_print, 0, "test { std.debug.print(\"\", .{}); }");
}

test "if_chains counts the branches of a whole chain once" {
    const three = "fn f() void { if (a) {} else if (b) {} else {} }";
    const five = "fn f() void { if (a) {} else if (b) {} else if (c) {} else if (d) {} else {} }";

    try expectCount(.if_chains, 0, three);
    try expectCount(.if_chains, 1, five);
}

test "switch_else needs every other prong to be a tag" {
    try expectCount(.switch_else, 1, "fn f() void { switch (a) { .b => {}, else => {} } }");
    try expectCount(.switch_else, 0, "fn f() void { switch (a) { 1 => {}, else => {} } }");
    try expectCount(.switch_else, 0, "fn f() void { switch (a) { .b, _ => {}, else => {} } }");
    try expectCount(.switch_else, 0, "fn f() void { switch (a) { .b => {}, inline else => {} } }");
}

test "minmax_prefix checks declared names" {
    try expectCount(.minmax_prefix, 1, "const max_len = 1;");
    try expectCount(.minmax_prefix, 1, "const A = struct {\n    /// B.\n    min_len: u8,\n};");
    try expectCount(.minmax_prefix, 0, "const len_max = std.max_len;");
}

test "unbounded_loops and index_names" {
    try expectCount(.unbounded_loops, 2, "fn f() void { while (true) {} g(.unlimited); }");
    try expectCount(.index_names, 1, "fn f() void { for (0..n) |item_count| {} }");
    try expectCount(.index_names, 0, "fn f() void { for (sizes, 0..) |size, i| {} }");
}

test "lint:allow needs the rule and a reason" {
    try expectCount(.abbreviations, 0, "// lint:allow abbreviations: C name\nconst tmp = 1;");
    try expectCount(.abbreviations, 1, "// lint:allow abbreviations:\nconst tmp = 1;");
    try expectCount(.abbreviations, 1, "// lint:allow debug_print: no\nconst tmp = 1;");
}

test "a .log finding is kept, not printed" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var terminal: std.Io.Writer.Allocating = .init(arena.allocator());
    var logged: std.ArrayList(Logged) = .empty;
    var tally: Tally = .{};
    const rules: Rules = .{ .abbreviations = .{ .level = .log, .banned_names = &.{"tmp"} } };
    const report: Report = .{
        .terminal = &terminal.writer,
        .arena = arena.allocator(),
        .logged = &logged,
    };

    try lintSource(arena.allocator(), rules, "a.zig", "const tmp = 1;", &tally, report);

    try testing.expectEqualStrings("", terminal.written());
    try testing.expectEqual(1, tally.logged_count);
    try testing.expectEqual(0, tally.warning_count + tally.error_count);
    try testing.expectEqualDeep(Logged{
        .path = "a.zig",
        .line = 1,
        .column = 7,
        .rule = .abbreviations,
        .message = "name 'tmp' says nothing about its use",
    }, logged.items[0]);
}

fn countUnformatted(source: [:0]const u8) !u32 {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var output: std.Io.Writer.Allocating = .init(arena.allocator());
    var tally: Tally = .{};
    var logged: std.ArrayList(Logged) = .empty;
    const report: Report = .{ .terminal = &output.writer, .arena = arena.allocator(), .logged = &logged };
    const rules: Rules = .{ .formatting = .{ .level = .reject } };

    try lintSource(arena.allocator(), rules, "case.zig", source, &tally, report);

    return tally.by_rule.get(.formatting);
}

test "formatting finds a file that zig fmt changes" {
    try testing.expectEqual(0, try countUnformatted("const a = 1;\n"));
    try testing.expectEqual(1, try countUnformatted("const  a = 1;\n"));
    try testing.expectEqual(1, try countUnformatted("const a = 1;"));
    try testing.expectEqual(0, try countUnformatted("// zig fmt: off\nconst  a = 1;\n"));
}
