//! The random inputs that the runner of `mutate` gives to each `std.testing.fuzz` test.
//! See mutate.md.
//!
//! A `std.testing.Smith` reads a slice as a length of 4 bytes and then the bytes.
//! Bytes with no such form give an empty slice each time, so each input here has
//! that form. Another read from the `Smith` also gets a value, but most often the
//! lowest one that it permits.

const std = @import("std");

/// The number of inputs for each fuzz test.
pub const count = 100;

/// An input holds this many slices, for a test that reads more than one.
pub const slice_count = 4;
/// The most bytes in one slice.
pub const slice_len_max = 255;
pub const prefix_len = @sizeOf(u32);

/// One input uses one of these, so that structure such as a line end or a long
/// run of zeros is frequent. An empty set means all bytes.
const alphabets = [_][]const u8{
    "",
    "0123456789-+_. ",
    "ab01 \t\r\n,;:=-_'\"\\/.\x00\xff",
    "\x00\x00\x00\x01",
};

/// Makes the same inputs in the same order on each run, so that a mutant and the
/// run with no mutant get the same values.
pub const Generator = struct {
    prng: std.Random.DefaultPrng = .init(0),
    buffer: [slice_count * (prefix_len + slice_len_max)]u8 = undefined,

    /// The next input. The call after it writes over the bytes.
    ///
    /// ```
    /// var smith: std.testing.Smith = .{ .in = generator.next() };
    /// ```
    pub fn next(generator: *Generator) []const u8 {
        const random = generator.prng.random();
        const alphabet = alphabets[random.uintLessThan(usize, alphabets.len)];
        var end: usize = 0;

        for (0..slice_count) |_| {
            // Short slices find most faults, and long ones reach the vector code.
            const len_bound: u32 = switch (random.uintLessThan(u8, 4)) {
                0, 1 => 8,
                2 => 32,
                3 => slice_len_max,
                4...std.math.maxInt(u8) => unreachable, // The random value is below 4.
            };
            const len = random.uintAtMost(u32, len_bound);
            std.mem.writeInt(u32, generator.buffer[end..][0..prefix_len], len, .little);
            end += prefix_len;

            for (generator.buffer[end..][0..len]) |*byte| {
                byte.* = if (alphabet.len == 0)
                    random.int(u8)
                else
                    alphabet[random.uintLessThan(usize, alphabet.len)];
            }
            end += len;
        }

        return generator.buffer[0..end];
    }
};
