const std = @import("std");
const testing = std.testing;
const callgraph = @import("../callgraph.zig");

fn expectArgs(expected: []const []const u8, argv: []const []const u8, host: std.Target.Cpu.Arch) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const actual = try callgraph.airArgs(arena.allocator(), argv, "patched", "lib", host);

    try testing.expectEqual(expected.len, actual.len);
    for (expected, actual) |wanted, arg| try testing.expectEqualStrings(wanted, arg);
}

const added = [_][]const u8{ "-fno-emit-bin", "--verbose-air", "--zig-lib-dir", "lib" };

test "airArgs makes a Debug build that writes no program" {
    try expectArgs(
        &([_][]const u8{ "patched", "test", "-Odebug", "-Mroot=src/a.zig", "-lc" } ++ added),
        &.{
            "zig",              "test",       "-Osafe",         "-Mroot=src/a.zig", "-lc",
            "-femit-bin=a.out", "--listen=-", "--test-no-exec", "--zig-lib-dir",    "other",
        },
        .aarch64,
    );
}

test "airArgs leaves out C files and their flags" {
    try expectArgs(
        &([_][]const u8{ "patched", "build-exe", "-Mroot=src/a.zig" } ++ added),
        &.{ "zig", "build-exe", "-cflags", "-std=c99", "--", "src/a.c", "src/b.S", "-Mroot=src/a.zig" },
        .aarch64,
    );
}

test "airArgs asks for LLVM on x86_64, by the target or by the computer" {
    const llvm = added ++ [_][]const u8{"-fllvm"};
    try expectArgs(
        &([_][]const u8{ "patched", "build-exe", "-target", "x86_64-linux" } ++ llvm),
        &.{ "zig", "build-exe", "-target", "x86_64-linux" },
        .aarch64,
    );
    try expectArgs(&([_][]const u8{ "patched", "build-exe" } ++ llvm), &.{ "zig", "build-exe" }, .x86_64);
    try expectArgs(
        &([_][]const u8{ "patched", "build-exe", "-target", "aarch64-linux" } ++ added),
        &.{ "zig", "build-exe", "-target", "aarch64-linux" },
        .x86_64,
    );
}

test "readEnv reads the values of zig env, with their escapes" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const text =
        \\.{
        \\    .lib_dir = "C:\\zig\\lib",
        \\    .version = "0.17.1",
        \\    .env = .{ .HOME = null },
        \\}
        \\
    ;
    const env = (try callgraph.readEnv(arena.allocator(), text)).?;

    try testing.expectEqualStrings("C:\\zig\\lib", env.lib_dir);
    try testing.expectEqualStrings("0.17.1", env.version);
    try testing.expectEqual(null, try callgraph.readEnv(arena.allocator(), ".{ .version = \"0.17.1\" }"));
}

test "isOfProject leaves out the programs of zig build" {
    const own = [_]@import("../../zig_build.zig").Module{.{ .name = "root", .path = "src/a.zig", .imports = &.{} }};
    const runner = [_]@import("../../zig_build.zig").Module{
        .{ .name = "root", .path = "/zig/lib/compiler/configurer.zig", .imports = &.{} },
    };

    try testing.expect(callgraph.isOfProject(&own, "/zig/lib"));
    try testing.expect(!callgraph.isOfProject(&runner, "/zig/lib"));
    try testing.expect(!callgraph.isOfProject(&.{}, "/zig/lib"));
}

test "locate gives a project file its path, and keeps other sources" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const program = try callgraph.locate(arena.allocator(), testing.io, .{
        .nodes = &.{
            .{ .name = "root/a", .source = .{ .module = "root", .file = "main.zig", .line = 1 }, .kind = .function },
            .{ .name = "root/b", .source = .{ .module = "root", .file = "test_runner.zig", .line = 2 }, .kind = .function },
        },
        .edges = &.{},
    }, null, &.{.{ .name = "root", .path = "src/main.zig", .imports = &.{} }});

    try testing.expectEqualStrings("", program.nodes[0].source.?.module);
    try testing.expectEqualStrings("src/main.zig", program.nodes[0].source.?.file);
    try testing.expectEqualStrings("root", program.nodes[1].source.?.module);
}

test "ofProject shows the files of the project, and its functions with no body" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const Node = @import("../air.zig").Node;
    const nodes = [_]Node{
        .{ .name = "root/a", .source = .{ .module = "", .file = "src/a.zig", .line = 1 }, .kind = .function },
        .{ .name = "dep/b", .source = .{ .module = "", .file = "zig-pkg/dep/b.zig", .line = 1 }, .kind = .function },
        .{ .name = "std/c", .source = .{ .module = "std", .file = "c.zig", .line = 1 }, .kind = .function },
        .{ .name = "up/d", .source = .{ .module = "", .file = "../up/d.zig", .line = 1 }, .kind = .function },
        .{ .name = "root/inner", .source = null, .kind = .function },
        .{ .name = "std/inner", .source = null, .kind = .function },
        .{ .name = "root/test_runner.log", .source = null, .kind = .function },
    };
    const Edge = @import("../air.zig").Edge;
    // Nothing of the project uses the last node.
    const edges = [_]Edge{
        .{ .from = @fromBackingInt(0), .to = @fromBackingInt(4), .kind = .inline_call },
        .{ .from = @fromBackingInt(0), .to = @fromBackingInt(5), .kind = .inline_call },
    };
    const shown = try callgraph.ofProject(arena.allocator(), .{ .nodes = &nodes, .edges = &edges }, &.{"zig-pkg"});

    try testing.expectEqualSlices(bool, &.{ true, false, false, false, true, false, false }, shown);
}

test "compilerOfRun takes the flag, then the variable" {
    try testing.expectEqualStrings("flag", callgraph.compilerOfRun("flag", "variable").?);
    try testing.expectEqualStrings("variable", callgraph.compilerOfRun(null, "variable").?);
    try testing.expectEqual(null, callgraph.compilerOfRun(null, ""));
    try testing.expectEqual(null, callgraph.compilerOfRun(null, null));
}
