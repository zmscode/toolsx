const std = @import("std");
const testing = std.testing;
const functions = @import("../functions.zig");

test "isBenchFile needs the name and the directory" {
    try testing.expect(functions.isBenchFile("src/hash/bench/hash_bench.zig"));
    try testing.expect(!functions.isBenchFile("src/hash/hash_bench.zig"));
    try testing.expect(!functions.isBenchFile("src/hash/bench/hash.zig"));
    try testing.expect(!functions.isBenchFile("hash_bench.zig"));
}

test "rootSource gives two files of one name two names" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const text = try functions.rootSource(arena.allocator(), &.{ "a/bench/x_bench.zig", "b/bench/x_bench.zig" });

    try testing.expectEqualStrings(
        \\pub const @"x" = @import("tree/a/bench/x_bench.zig");
        \\pub const @"x_2" = @import("tree/b/bench/x_bench.zig");
        \\
    , text);
}

test "compileArgs builds each module for speed and renames the root" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const argv = [_][]const u8{
        "zig",     "test",                          "-Odebug", "--dep", "stdx",       "-Mroot=src/root.zig",
        "-Odebug", "-Mstdx=zig-pkg/stdx/src/a.zig", "--name",  "test",  "--listen=-",
    };

    const found = try functions.compileArgs(arena.allocator(), testing.io, .{
        .zig = "zig",
        .command = .{ .argv = &argv },
        .package_name = "mylib",
        .work = "work",
    }, "work/runner");
    const line = try std.mem.join(arena.allocator(), " ", found);

    try testing.expectEqualStrings("zig build-exe --dep bench=toolsx_bench --dep benchmarks -Ofast " ++
        "-Mroot=work/runner.zig --dep bench=toolsx_bench --dep stdx --dep mylib=project " ++
        "-Ofast -Mbenchmarks=work/root.zig -Ofast -Mtoolsx_bench=work/bench.zig " ++
        "--dep stdx -Ofast -Mproject=src/root.zig -Ofast -Mstdx=zig-pkg/stdx/src/a.zig " ++
        "--name toolsx_bench_runner -femit-bin=work/runner", line);
}
