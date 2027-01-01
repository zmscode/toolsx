//! The counters of a trace: for each one its first, lowest, highest and last
//! value. It keeps no list of samples, so the memory does not grow with them.

const std = @import("std");
const Allocator = std.mem.Allocator;

/// The most different counters.
pub const counters_max = 4096;

/// What tells one counter from another. Samples of all threads with one key are
/// one counter.
pub const Key = struct {
    /// The process of the events.
    process_id: i128,
    /// The name of the counter.
    name: []const u8,
    /// The key in `args`, or empty for `value`, which `stdx.trace` writes.
    series: []const u8,
};

/// One value of a counter, and where it was recorded.
pub const Sample = struct {
    /// When it was recorded.
    time_ns: i64,
    /// The thread that recorded it.
    thread_id: i128,
    /// The path of the innermost span open on the thread, or `paths.none`.
    path: u32,
    /// The new value of the counter.
    value: f64,
};

/// One counter. The samples of the threads are not in time order in the file, so
/// the first and the last one are by time.
pub const Totals = struct {
    /// The number of samples.
    sample_count: u64,
    /// The first sample by time.
    first: Sample,
    /// The last sample by time.
    last: Sample,
    /// The lowest value.
    lowest: f64,
    /// The first sample, by time, with the highest value.
    peak: Sample,

    fn add(totals: *Totals, sample: Sample) void {
        totals.sample_count += 1;
        if (sample.time_ns < totals.first.time_ns) totals.first = sample;
        if (sample.time_ns >= totals.last.time_ns) totals.last = sample;
        totals.lowest = @min(totals.lowest, sample.value);
        const higher = sample.value > totals.peak.value;
        const earlier = sample.value == totals.peak.value and sample.time_ns < totals.peak.time_ns;
        if (higher or earlier) totals.peak = sample;
    }
};

const Context = struct {
    pub fn hash(_: Context, key: Key) u32 {
        var hasher: std.hash.Wyhash = .init(0);
        std.hash.autoHash(&hasher, key.process_id);
        std.hash.autoHash(&hasher, key.name.len);
        hasher.update(key.name);
        hasher.update(key.series);

        return @truncate(hasher.final());
    }

    pub fn eql(_: Context, a: Key, b: Key, _: usize) bool {
        return a.process_id == b.process_id and std.mem.eql(u8, a.name, b.name) and
            std.mem.eql(u8, a.series, b.series);
    }
};

/// Gets the samples and keeps the totals of each counter.
pub const Counters = struct {
    /// The totals of each counter.
    map: std.ArrayHashMapUnmanaged(Key, Totals, Context, true) = .empty,

    /// Adds one sample. A new counter gets its own copy of the strings of `key`.
    pub fn add(
        /// The totals. The call changes them.
        counters: *Counters,
        /// Holds the totals and the strings.
        arena: Allocator,
        /// The counter of the sample.
        key: Key,
        /// The value, with where it was recorded.
        sample: Sample,
    ) (Allocator.Error || error{TooManyCounters})!void {
        const entry = try counters.map.getOrPut(arena, key);
        if (entry.found_existing) return entry.value_ptr.add(sample);
        if (counters.map.count() > counters_max) return error.TooManyCounters;
        entry.key_ptr.name = try arena.dupe(u8, key.name);
        entry.key_ptr.series = try arena.dupe(u8, key.series);
        entry.value_ptr.* = .{
            .sample_count = 1,
            .first = sample,
            .last = sample,
            .lowest = sample.value,
            .peak = sample,
        };
    }
};
