//! The result of a run as JSON, for `--json` and for the history file.

const std = @import("std");
const builtin = @import("builtin");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const stdx = @import("stdx");
const bench = @import("bench.zig");
const report = @import("report.zig");

/// The version of the format.
pub const format_version = 1;
/// The largest history file that the tool reads.
const history_bytes_max = 64 * 1024 * 1024;

/// The computer and the compiler of a run. Times of different ones do not compare.
pub const Machine = struct {
    os: []const u8,
    arch: []const u8,
    cpu: []const u8,
    cpu_count: usize,
    zig_version: []const u8,

    /// The computer that this program was built on, with `zig_version`.
    pub fn current(zig_version: []const u8) Machine {
        return .{
            .os = @tagName(builtin.os.tag),
            .arch = @tagName(builtin.cpu.arch),
            .cpu = builtin.cpu.model.name,
            .cpu_count = std.Thread.getCpuCount() catch 0,
            .zig_version = zig_version,
        };
    }

    /// True when the times of both can be compared.
    pub fn matches(machine: Machine, other: Machine) bool {
        inline for (@typeInfo(Machine).@"struct".field_names) |name| {
            const mine = @field(machine, name);
            const theirs = @field(other, name);
            const same = if (@TypeOf(mine) == usize) mine == theirs else std.mem.eql(u8, mine, theirs);
            if (!same) return false;
        }

        return true;
    }
};

/// The time that one part of the work took.
pub const PhaseTime = struct { name: []const u8, ns: u64 };

/// The build measurement of `--build`.
pub const Build = struct {
    /// With an empty local cache.
    cold_ns: u64,
    /// With no change.
    warm_ns: u64,
    /// The installed programs.
    programs: []const struct { name: []const u8, bytes: u64 },
};

/// What a run knows besides its results.
pub const Run = struct {
    machine: Machine,
    /// When the run started.
    time: Io.Timestamp,
    /// The commit of the files. Null without version control.
    commit: ?[]const u8 = null,
    seed: u64 = 0,
    phases: []const PhaseTime = &.{},
    build: ?Build = null,
};

/// One benchmark in the file.
const Entry = struct {
    name: []const u8,
    failed: bool,
    mean_ns: ?f64,
    deviation_ns: ?f64,
    median_ns: ?f64,
    warnings: []const []const u8,
    cpu_user_ns: ?f64,
    cpu_system_ns: ?f64,
    memory_peak_bytes: ?u64,
    allocations: ?f64,
    bytes: ?f64,
    /// Empty in the history.
    times_ns: []const f64,
};

const Document = struct {
    version: u32 = format_version,
    time: []const u8,
    commit: ?[]const u8,
    seed: u64,
    machine: Machine,
    phases: []const PhaseTime,
    build: ?Build,
    benchmarks: []const Entry,
};

fn warningNames(arena: Allocator, one: bench.Measured, summary: stdx.math.SampleSummary) ![]const []const u8 {
    var names: std.ArrayList([]const u8) = .empty;
    var found = report.warnings(one, summary).iterator();
    while (found.next()) |warning| try names.append(arena, @tagName(warning));

    return names.items;
}

fn entryOf(arena: Allocator, one: bench.Measured, with_times: bool) !Entry {
    const summary = try report.summarise(arena, one.times_ns);

    return .{
        .name = one.name,
        .failed = one.failure != null,
        .mean_ns = if (summary) |found| found.mean else null,
        .deviation_ns = if (summary) |found| found.deviation else null,
        .median_ns = if (summary) |found| found.median else null,
        .warnings = if (summary) |found| try warningNames(arena, one, found) else &.{},
        .cpu_user_ns = one.cpu_user_ns,
        .cpu_system_ns = one.cpu_system_ns,
        .memory_peak_bytes = one.memory_peak_bytes,
        .allocations = one.allocations,
        .bytes = one.bytes,
        .times_ns = if (with_times) one.times_ns else &.{},
    };
}

/// Writes one line of JSON.
pub fn write(
    /// Memory for the work.
    arena: Allocator,
    writer: *Io.Writer,
    run: Run,
    results: []const bench.Measured,
    /// Writes each sample too.
    with_times: bool,
) !void {
    const entries = try arena.alloc(Entry, results.len);
    for (entries, results) |*entry, one| entry.* = try entryOf(arena, one, with_times);
    var time: Io.Writer.Allocating = .init(arena);
    try stdx.time.writeRfc3339(&time.writer, run.time, .seconds);
    const document: Document = .{
        .time = time.written(),
        .commit = run.commit,
        .seed = run.seed,
        .machine = run.machine,
        .phases = run.phases,
        .build = run.build,
        .benchmarks = entries,
    };
    try std.json.Stringify.value(document, .{}, writer);
    try writer.writeByte('\n');
}

/// The machine of the last line of a history. Null when there is none, or the
/// line is not correct.
pub fn lastMachine(arena: Allocator, history: []const u8) ?Machine {
    const text = std.mem.trimEnd(u8, history, "\n");
    if (text.len == 0) return null;
    const start = if (std.mem.findScalarLast(u8, text, '\n')) |at| at + 1 else 0;
    const Line = struct { machine: Machine };
    // A line that cannot be read says nothing about the machine.
    const line = std.json.parseFromSliceLeaky(Line, arena, text[start..], .{
        .ignore_unknown_fields = true,
    }) catch return null;

    return line.machine;
}

/// Adds a line to the history file, and returns true when the line before it came
/// from a different computer or compiler.
pub fn append(
    /// Memory for the work.
    arena: Allocator,
    io: Io,
    path: []const u8,
    run: Run,
    results: []const bench.Measured,
) !bool {
    const cwd = Io.Dir.cwd();
    if (std.fs.path.dirname(path)) |directory| try cwd.createDirPath(io, directory);
    const old = cwd.readFileAlloc(io, path, arena, .limited(history_bytes_max)) catch |err| old: {
        if (err != error.FileNotFound) return err;
        break :old "";
    };
    var line: Io.Writer.Allocating = .init(arena);
    try write(arena, &line.writer, run, results, false);
    const file = try cwd.createFile(io, path, .{ .truncate = false });
    defer file.close(io);
    try file.writePositionalAll(io, line.written(), old.len);
    const last = lastMachine(arena, old) orelse return false;

    return !last.matches(run.machine);
}
