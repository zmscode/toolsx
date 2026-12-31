const std = @import("std");
const testing = std.testing;
const isScoreEnough = @import("../mutate.zig").isScoreEnough;

test "isScoreEnough compares the share of caught mutants with the limit" {
    try testing.expect(isScoreEnough(1, 1, 0, 50));
    try testing.expect(!isScoreEnough(1, 1, 0, 51));
    try testing.expect(isScoreEnough(0, 5, 0, 0));
}

test "isScoreEnough fails when the tests reach no mutant" {
    try testing.expect(!isScoreEnough(0, 0, 3, 1));
    try testing.expect(isScoreEnough(0, 0, 0, 100));
}
