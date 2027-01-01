const std = @import("std");
const testing = std.testing;
const air = @import("../air.zig");

/// One block of a function in the module `root`, at a line from 0.
inline fn function(comptime name: []const u8, comptime line: []const u8, comptime body: []const u8) []const u8 {
    return "# Source: root:a.zig:" ++ line ++ "\n# Begin Function AIR: " ++ name ++ ":\n" ++
        body ++ "# End Function AIR: " ++ name ++ "\n\n";
}

inline fn call(comptime name: []const u8) []const u8 {
    return "  %1!= call(<fn () void, (function 'root/" ++ name ++ "')>, [])\n";
}

fn find(program: air.Program, name: []const u8) !air.NodeIndex {
    for (program.nodes, 0..) |node, index| {
        if (std.mem.eql(u8, node.name, name)) return @fromBackingInt(@intCast(index));
    }

    return error.NodeNotFound;
}

fn expectEdge(program: air.Program, from: []const u8, to: []const u8, kind: air.EdgeKind) !void {
    const wanted: air.Edge = .{ .from = try find(program, from), .to = try find(program, to), .kind = kind };
    for (program.edges) |edge| {
        if (std.meta.eql(edge, wanted)) return;
    }

    return error.EdgeNotFound;
}

test "parse reads the nodes, their sources and a call" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const text = function("a.main", "13", "  # AIR Instructions: 2\n" ++ call("a.run")) ++
        function("a.run", "0", "");
    const program = try air.parse(arena.allocator(), text);

    try testing.expectEqual(2, program.nodes.len);
    const source = program.nodes[0].source.?;
    try testing.expectEqualStrings("root", source.module);
    try testing.expectEqualStrings("a.zig", source.file);
    try testing.expectEqual(14, source.line);
    try testing.expectEqual(1, program.edges.len);
    try expectEdge(program, "root/a.main", "root/a.run", .call);
}

test "parse keeps each instance of a generic function apart" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    // Joined instances would say that `a.one` leads to what `a.two` passes.
    const text = function("a.one", "9", call("a.sort__func_1")) ++ function("a.two", "8", call("a.sort__func_2")) ++
        function("a.sort__func_1", "2", "") ++ function("a.sort__func_2", "2", "");
    const program = try air.parse(arena.allocator(), text);

    try testing.expectEqual(4, program.nodes.len);
    try testing.expectEqual(2, program.edges.len);
    try testing.expect(program.edges[0].to != program.edges[1].to);
    for (program.nodes[2..]) |node| {
        try testing.expectEqualStrings("root/a.sort", node.name);
        try testing.expect(node.is_instance);
    }
}

test "parse gives the calls in an inline block to the inline function" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const text = function("a.main", "9",
        \\  %1!= dbg_inline_block(void, <fn () void, (function 'root/a.inner')>, {
        \\    %2!= call(<fn () void, (function 'root/a.deep')>, [])
        \\    %3!= br(%1, @.void_value)
        \\  })
        \\  %4!= call(<fn () void, (function 'root/a.after')>, [])
        \\
    ) ++ function("a.deep", "1", "") ++ function("a.after", "2", "");
    const program = try air.parse(arena.allocator(), text);

    try testing.expectEqual(null, program.nodes[@backingInt(try find(program, "root/a.inner"))].source);
    try expectEdge(program, "root/a.main", "root/a.inner", .inline_call);
    try expectEdge(program, "root/a.inner", "root/a.deep", .call);
    try expectEdge(program, "root/a.main", "root/a.after", .call);
}

/// A block of a function that has a `# Type:` line.
inline fn typed(comptime name: []const u8, comptime line: []const u8, comptime fn_type: []const u8) []const u8 {
    return "# Source: root:a.zig:" ++ line ++ "\n# Type: " ++ fn_type ++ "\n# Begin Function AIR: " ++ name ++
        ":\n# End Function AIR: " ++ name ++ "\n\n";
}

test "parse counts a call through a value with no function of its type" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const text = function("a.main", "9",
        \\  %5!= call(%4!: fn (u32) void, [<*const fn () void, &root/a.callback>])
        \\
    ) ++ typed("a.callback", "1", "fn () void");
    const program = try air.parse(arena.allocator(), text);

    try testing.expectEqual(1, program.nodes[0].indirect_call_count);
    try testing.expectEqual(1, program.edges.len);
    try expectEdge(program, "root/a.main", "root/a.callback", .reference);
}

test "parse links a call through a value to each function of its type that has its address taken" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    // The pointer has a wider error set than the function.
    const text = function("a.main", "9",
        \\  %1!= store(%0, <*const fn (u32, [2]u8) anyerror!void, &root/a.taken>)
        \\  %2!= store(%0, <*const fn () void, &root/a.other>)
        \\  %5!= call(%4!: fn (u32, [2]u8) anyerror!void, [<u32, 1>, %3!])
        \\
    ) ++ typed("a.taken", "1", "fn (u32, [2]u8) error{Bad}!void") ++
        typed("a.free", "2", "fn (u32, [2]u8) error{Bad}!void") ++ typed("a.other", "3", "fn () void");
    const program = try air.parse(arena.allocator(), text);

    try expectEdge(program, "root/a.main", "root/a.taken", .may_call);
    // `a.free` has the type, but nothing takes its address.
    try testing.expectError(error.EdgeNotFound, expectEdge(program, "root/a.main", "root/a.free", .may_call));
    try testing.expectError(error.EdgeNotFound, expectEdge(program, "root/a.main", "root/a.other", .may_call));
    try testing.expectEqual(0, program.nodes[0].indirect_call_count);
}

test "parse rejects a call through a value with no type" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const text = function("a.main", "9", "  %5!= call(%4!, [])\n");

    try testing.expectError(error.OldPatch, air.parse(arena.allocator(), text));
}

test "parse separates the target of a call from a function argument" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const text = function("a.main", "9",
        \\  %2!= call(<fn (anytype) void, (function 'root/a.each')>, [<fn () void, (function 'root/a.item')>])
        \\  %3!= call(<*const fn () void, &root/a.direct>, [])
        \\  %4!= call(<fn () void, (extern 'puts')>, [<fn () void, (function 'root/a.item')>])
        \\
    ) ++ function("a.each", "1", "") ++ function("a.item", "2", "") ++ function("a.direct", "3", "");
    const program = try air.parse(arena.allocator(), text);

    try testing.expectEqual(3, program.edges.len);
    try expectEdge(program, "root/a.main", "root/a.each", .call);
    try expectEdge(program, "root/a.main", "root/a.item", .reference);
    try expectEdge(program, "root/a.main", "root/a.direct", .call);
}

test "parse follows a value to its functions, and skips debug data and strings" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const value =
        \\# Source: root:a.zig:4
        \\# Begin Value: a.table:
        \\.{ .run = &root/a.run, .name = "&root/a.main (function 'root/a.main')" }
        \\# End Value
        \\
    ;
    const text = function("a.main", "9",
        \\  %1!= dbg_var_val(<fn () void, (function 'root/a.unused')>, "f")
        \\  %2 = load(<*const Table, &root/a.table.run>)
        \\
    ) ++ value ++ value ++ function("a.run", "1", "");
    const program = try air.parse(arena.allocator(), text);

    try testing.expectEqual(3, program.nodes.len);
    try testing.expectEqual(2, program.edges.len);
    try expectEdge(program, "root/a.main", "root/a.table", .reference);
    try expectEdge(program, "root/a.table", "root/a.run", .reference);
}

test "parse reads a name with brackets" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const text = function("a.main", "9",
        \\  %1!= store(%0, <*const fn () void, &root/a.List(struct { u32, bool }).get>)
        \\
    ) ++ function("a.List(struct { u32, bool }).get", "1", "");
    const program = try air.parse(arena.allocator(), text);

    try expectEdge(program, "root/a.main", "root/a.List(struct { u32, bool }).get", .reference);
}

test "parse rejects AIR that is not complete" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    try testing.expectError(error.MissingSource, air.parse(gpa, "# Begin Function AIR: a.main:\n"));
    try testing.expectError(error.Truncated, air.parse(gpa, "# Source: root:a.zig:1\n# Begin Value: a.x:\n1\n"));
    try testing.expectError(error.BadSource, air.parse(gpa, "# Source: a.zig\n# Begin Value: a.x:\n"));
}

/// Blocks with each mark that the reader looks for, also inside a string.
const sample = function("a.main", "13", call("a.run") ++
    "  %2 = store_safe(&root/a.table, <*const u8, \"(function 'root/a.no') # End &root/a.no\">)\n") ++
    function("a.run", "0", call("a.sort__func_1")) ++
    "# Source: root:a.zig:4\n# Begin Value: a.table:\n  &root/a.main\n# End Value: a.table\n";

/// Any text gives an error or a graph whose edges have both ends.
fn expectSound(text: []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const program = air.parse(arena.allocator(), text) catch return;
    for (program.edges) |edge| {
        try testing.expect(@backingInt(edge.from) < program.nodes.len);
        try testing.expect(@backingInt(edge.to) < program.nodes.len);
    }
}

test "parse takes text that is cut or changed" {
    for (0..sample.len + 1) |end| {
        try expectSound(sample[0..end]);
        try expectSound(sample[end..]);
    }
    const marks = [_][]const u8{ "\"", "\\", "(function '", "')", "&", "/", ":", "\n", "# End ", "# Source: " };
    var random: std.Random.DefaultPrng = .init(testing.random_seed);
    var buffer: [sample.len + 16]u8 = undefined;
    for (0..2000) |_| {
        const at = random.random().uintLessThan(usize, sample.len);
        const mark = marks[random.random().uintLessThan(usize, marks.len)];
        const text = try std.fmt.bufPrint(&buffer, "{s}{s}{s}", .{ sample[0..at], mark, sample[at..] });
        try expectSound(text);
    }
}

test "fuzz the reader of AIR" {
    try testing.fuzz({}, fuzzParse, .{ .corpus = &.{sample} });
}

fn fuzzParse(_: void, smith: *testing.Smith) !void {
    var buffer: [1024]u8 = undefined;
    try expectSound(buffer[0..smith.slice(&buffer)]);
}
