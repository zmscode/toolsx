const std = @import("std");
const memory = @import("../memory.zig");

const testing = std.testing;
const footprint = memory.footprint;
const kibibytes = memory.kibibytes;

test "this process uses memory, and it grows with an allocation" {
    const pid = std.c.getpid();
    const before = footprint(pid);
    const block = try std.heap.page_allocator.alloc(u8, 64 << 20);
    defer std.heap.page_allocator.free(block);
    @memset(block, 1);

    try std.testing.expect(before > 0);
    try std.testing.expect(footprint(pid) >= before + (32 << 20));
}

test "reads a line of /proc/<pid>/status" {
    try std.testing.expectEqual(@as(u64, 2048), kibibytes("Name: a\nVmRSS:\t    2048 kB\n", "VmRSS:"));
    try std.testing.expectEqual(@as(u64, 0), kibibytes("Name: a\n", "VmSwap:"));
}
