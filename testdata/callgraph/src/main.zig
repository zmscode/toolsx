//! One of each kind of call. A change here changes `expected.dot`.

const std = @import("std");

const table = [_]*const fn () void{listed};

const Counter = struct {
    count: u32 = 0,

    fn add(counter: *Counter) void {
        counter.count += 1;
    }
};

pub fn main() void {
    direct();
    inlined();
    var counter: Counter = .{};
    counter.add();
    generic(u8);
    generic(u16);
    var index: usize = 0;
    _ = &index;
    table[index]();
    recurse(3);
    even(4);
    var values = [_]u8{ 2, 1 };
    std.mem.sort(u8, &values, {}, isLess);
}

fn direct() void {}

inline fn inlined() void {
    fromInline();
}

fn fromInline() void {}

fn generic(comptime T: type) void {
    _ = @sizeOf(T);
    fromGeneric();
}

fn fromGeneric() void {}

fn listed() void {}

fn recurse(n: u8) void {
    if (n > 0) recurse(n - 1);
}

fn even(n: u8) void {
    if (n > 0) odd(n - 1);
}

fn odd(n: u8) void {
    if (n > 0) even(n - 1);
}

fn isLess(_: void, a: u8, b: u8) bool {
    return a < b;
}

test "direct" {
    direct();
}
