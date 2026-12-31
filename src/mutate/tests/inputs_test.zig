const std = @import("std");
const inputs = @import("../inputs.zig");

const count = inputs.count;
const prefix_len = inputs.prefix_len;
const slice_count = inputs.slice_count;
const slice_len_max = inputs.slice_len_max;
const Generator = inputs.Generator;

const testing = std.testing;

// The form of an input is not a public contract of `std`, so this finds a change.
test "a Smith reads each slice of an input" {
    var generator: Generator = .{};
    var total: usize = 0;
    var newlines: usize = 0;

    for (0..count) |_| {
        const input = generator.next();
        var smith: testing.Smith = .{ .in = input };
        var start: usize = 0;

        for (0..slice_count) |_| {
            var buffer: [slice_len_max]u8 = undefined;
            const bytes = buffer[0..smith.slice(&buffer)];
            const len = std.mem.readInt(u32, input[start..][0..prefix_len], .little);
            start += prefix_len;

            try testing.expectEqualSlices(u8, input[start..][0..len], bytes);
            start += len;
            total += bytes.len;
            newlines += std.mem.countScalar(u8, bytes, '\n');
        }
        try testing.expectEqual(input.len, start);
    }

    try testing.expect(total > count);
    try testing.expect(newlines > 0);
}

test "two generators make the same inputs" {
    var first: Generator = .{};
    var second: Generator = .{};

    for (0..count) |_| try testing.expectEqualSlices(u8, first.next(), second.next());
}
