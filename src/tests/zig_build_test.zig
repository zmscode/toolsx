const std = @import("std");
const testing = std.testing;
const zig_build = @import("../zig_build.zig");

fn expectWords(line: []const u8, expected: []const []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const words = try zig_build.splitWords(arena.allocator(), line);

    try testing.expectEqual(expected.len, words.len);
    for (expected, words) |text, word| try testing.expectEqualStrings(text, word.text);
}

test "splitWords removes the quotes and escapes that Zig writes" {
    try expectWords("zig test -Mroot=a.zig", &.{ "zig", "test", "-Mroot=a.zig" });
    try expectWords("\"/a b/zig\" test \"-Mroot=x\\\"y\\\\z\"", &.{ "/a b/zig", "test", "-Mroot=x\"y\\z" });
    try expectWords("\"one\\ntwo\\303\\251 \\$x\"", &.{"one\ntwo\xc3\xa9 $x"});
    // The argument file has quotes around each argument.
    try expectWords("\"-lc\" \"-Mroot=src/a b.zig\"", &.{ "-lc", "-Mroot=src/a b.zig" });
}

test "parseLine reads the directory, the settings and the arguments" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const command = (try zig_build.parseLine(
        arena.allocator(),
        "info(verbose): cd lib && NAME=\"a b\" /usr/bin/zig test --listen=-",
    )).?;

    try testing.expectEqualStrings("lib", command.cwd.?);
    try testing.expectEqual(3, command.argv.len);
    try testing.expectEqualStrings("/usr/bin/zig", command.argv[0]);
    try testing.expect(zig_build.isTestCompile(command.argv));
}

test "parseLine skips a line without a command" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    try testing.expectEqual(null, try zig_build.parseLine(arena.allocator(), "error: no step"));
}

test "isTestCompile is false for a run of a test program" {
    try testing.expect(!zig_build.isTestCompile(&.{ "./.zig-cache/o/1/test", "--listen=-" }));
    try testing.expect(!zig_build.isTestCompile(&.{ "/usr/bin/zig", "build-exe" }));
}

const test_command = [_][]const u8{
    "zig",          "test",            "-Osafe",        "--dep", "options",
    "-Mroot=a.zig", "-Moptions=o.zig", "--test-runner", "r.zig", "--name",
    "test",         "--listen=-",
};

test "modules gives each module with its imports, the root first" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const found = try zig_build.modules(arena.allocator(), &test_command);

    try testing.expectEqual(2, found.len);
    try testing.expectEqualStrings("a.zig", found[0].path.?);
    try testing.expectEqualStrings("options", found[0].imports[0]);
    try testing.expectEqualStrings("options", found[1].name);
    try testing.expectEqual(0, found[1].imports.len);
}

fn expectArgs(expected: []const []const u8, actual: []const []const u8) !void {
    try testing.expectEqual(expected.len, actual.len);
    for (expected, actual) |a, b| try testing.expectEqualStrings(a, b);
}

test "listArgs replaces the test runner and runs nothing" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const copy = try zig_build.listArgs(arena.allocator(), &test_command, "names.zig", "/tmp/0");

    try expectArgs(&.{
        "zig",          "test",            "-Osafe",            "--dep", "options",
        "-Mroot=a.zig", "-Moptions=o.zig", "--name",            "test",  "--test-runner",
        "names.zig",    "--test-no-exec",  "-femit-bin=/tmp/0",
    }, copy);
}

test "docsArgs builds the pages of the same modules" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const copy = try zig_build.docsArgs(arena.allocator(), &test_command, "app", "docs");

    try expectArgs(&.{
        "zig",           "build-obj",       "-Osafe", "--dep", "options",
        "-Mroot=a.zig",  "-Moptions=o.zig", "--name", "app",   "-femit-docs=docs",
        "-fno-emit-bin",
    }, copy);
}

test "reads a command line that zig coloured" {
    var memory: std.heap.ArenaAllocator = .init(testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();

    const line = "\x1b[32m\x1b[1minfo\x1b[0m\x1b[2m\x1b[1m(verbose): \x1b[0mzig test -Mroot=a.zig";
    const plain = try zig_build.withoutColour(arena, line);
    try testing.expectEqualStrings("info(verbose): zig test -Mroot=a.zig", plain);

    const command = (try zig_build.parseLine(arena, plain)).?;
    try testing.expectEqualStrings("-Mroot=a.zig", command.argv[2]);
}

test "argsFile takes an @ argument, but not the name of a module" {
    try testing.expectEqualStrings("args.txt", zig_build.argsFile("test", "@args.txt").?);
    try testing.expectEqual(null, zig_build.argsFile("--dep", "@build"));
    try testing.expectEqual(null, zig_build.argsFile("test", "-M@build=build.zig"));
}

test "isCompile takes each command that compiles Zig" {
    try testing.expect(zig_build.isCompile(&.{ "/usr/bin/zig", "build-exe" }));
    try testing.expect(zig_build.isCompile(&.{ "zig", "test" }));
    try testing.expect(!zig_build.isCompile(&.{ "zig", "fmt" }));
    try testing.expect(!zig_build.isCompile(&.{ "install", "-C" }));
}
