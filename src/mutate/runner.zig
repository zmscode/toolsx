//! The test runner that `mutate` builds into the test binary. See mutate.md.
//!
//! It is the root module of the test build. Mutated code reads the active mutant,
//! and marks the mutants that it reaches, through `@import("root").mutate_rt`.
//!
//! The first argument selects the mode:
//!
//! - `record <out> <mutant_count> <parallel> <memory>`: run each test alone in a
//!   forked process. Write its CPU time, its memory and the mutants that it reaches.
//! - `run <plan> <out> <parallel>`: run each mutant of the plan in a forked process.
//! - `exec <plan> <out> <parallel>`: as `run`, but start a new image for each mutant.
//! - `one <mutant> <memory> <test/cpu_us/wall_us>...`: run one mutant in this
//!   process.
//!
//! With no mode, it runs all tests with no active mutant.
//!
//! It needs `fork`, so it runs on macOS and Linux.

const builtin = @import("builtin");
const std = @import("std");
const testing = std.testing;
const c = std.c;
const Allocator = std.mem.Allocator;
const Io = std.Io;
const memory = @import("memory.zig");
const inputs = @import("inputs.zig");

/// What mutated code reads. `active` 0 selects no mutant.
pub const mutate_rt = struct {
    pub var active: u32 = 0;
    /// One byte for each mutant ID. A mutant site sets its byte when it runs.
    pub var hits: [*]u8 = &hits_unused;
    /// Set when the mutant would give a value that differs from the original.
    pub var differs: [*]u8 = &hits_unused;
};

/// The largest mutant ID.
pub const mutant_id_max = 1 << 20;
var hits_unused: [mutant_id_max + 1]u8 = @splat(0);

const exit_pass = 0;
const exit_fail = 101;
const exit_crash = 102;
const exit_memory = 103;
const plan_bytes_max = 256 * 1024 * 1024;

pub const std_options: std.Options = .{
    .logFn = logFn,
    // A segfault must end the process at once, without a slow stack trace.
    .enable_segfault_handler = false,
};

var log_err_count: usize = 0;
/// True in a child. A child prints nothing: a stack trace costs much time.
var quiet: bool = false;

pub const panic = std.debug.FullPanic(panicFn);

fn panicFn(message: []const u8, first_trace_address: ?usize) noreturn {
    if (quiet) c._exit(exit_crash);
    std.debug.defaultPanic(message, first_trace_address);
}

fn logFn(
    comptime level: std.log.Level,
    comptime scope: @EnumLiteral(),
    comptime format: []const u8,
    args: anytype,
) void {
    if (@backingInt(level) <= @backingInt(std.log.Level.err)) log_err_count +|= 1;
    if (quiet or @backingInt(level) > @backingInt(testing.log_level)) return;
    // lint:allow debug_print: the runner has no other output
    std.debug.print("[" ++ @tagName(scope) ++ "] (" ++ @tagName(level) ++ "): " ++ format ++ "\n", args);
}

/// `std.testing.fuzz` calls this. It runs the corpus, an empty input and then
/// `inputs.count` random inputs.
pub fn fuzz(
    context: anytype,
    comptime testOne: fn (@TypeOf(context), *testing.Smith) anyerror!void,
    options: testing.FuzzInputOptions,
) anyerror!void {
    for (options.corpus) |input| {
        var smith: testing.Smith = .{ .in = input };
        try testOne(context, &smith);
    }

    var smith: testing.Smith = .{ .in = "" };
    try testOne(context, &smith);

    var generator: inputs.Generator = .{};
    for (0..inputs.count) |_| {
        var random_smith: testing.Smith = .{ .in = generator.next() };
        try testOne(context, &random_smith);
    }
}

pub fn main(init: std.process.Init.Minimal) void {
    var arena_state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    const arena = arena_state.allocator();

    start(init, arena) catch |err| std.process.fatal("mutate runner: {t}", .{err});
}

fn start(init: std.process.Init.Minimal, arena: Allocator) !void {
    const args = try init.args.toSlice(arena);
    if (args.len < 2) return runAll(init);

    const mode = args[1];
    const io = Io.Threaded.global_single_threaded.io();

    if (std.mem.eql(u8, mode, "record")) return record(init, io, arena, args[2..]);
    if (std.mem.eql(u8, mode, "run")) return runPlan(init, io, arena, args[2..], null);
    if (std.mem.eql(u8, mode, "exec")) return runPlan(init, io, arena, args[2..], args[0]);
    if (std.mem.eql(u8, mode, "one")) return runOne(init, arena, args[2..]);

    std.process.fatal("mutate runner: unknown mode '{s}'", .{mode});
}

/// The normal test run, so that the binary also works without `mutate`.
fn runAll(init: std.process.Init.Minimal) void {
    var fail_count: usize = 0;
    for (0..builtin.test_functions.len) |test_index| {
        if (runTest(init, test_index)) continue;
        fail_count += 1;
        // lint:allow debug_print: the runner has no other output
        std.debug.print("failed: {s}\n", .{builtin.test_functions[test_index].name});
    }

    if (fail_count > 0) std.process.exit(1);
}

/// Runs one test as the standard runner does. Returns false when it fails.
fn runTest(init: std.process.Init.Minimal, test_index: usize) bool {
    testing.environ = init.environ;
    testing.allocator_instance = .init(std.heap.page_allocator, .{
        .canary = 0xc3a701ba,
        // A trace for each allocation costs much time, and no one reads it here.
        .stack_trace_frames = 0,
    });
    testing.io_instance = .init(testing.allocator, .{
        .argv0 = .init(init.args),
        .environ = init.environ,
    });
    testing.log_level = .warn;
    log_err_count = 0;

    const test_fn = builtin.test_functions[test_index];
    const passed = if (test_fn.func()) |_| true else |err| err == error.SkipZigTest;

    testing.io_instance.deinit();
    const leak_count = testing.allocator_instance.deinit();

    return passed and leak_count == 0 and log_err_count == 0;
}

/// One child process: a mutant and the tests to run with it.
const Job = struct {
    mutant: u32,
    /// The memory in bytes that the child can use. A runaway loop ends here.
    memory: u64,
    /// The tests, in the order in which they run.
    tests: []const u32,
};

/// The limits of one test. They are the same for each mutant.
const Limit = struct {
    cpu_us: u64,
    wall_us: u64,

    /// Reads `cpu_us/wall_us`.
    fn parse(text: []const u8) !Limit {
        var parts = std.mem.splitScalar(u8, text, '/');
        const cpu_us = try std.fmt.parseInt(u64, parts.first(), 10);
        const wall_us = try std.fmt.parseInt(u64, parts.next() orelse return error.BadPlan, 10);

        return .{ .cpu_us = cpu_us, .wall_us = wall_us };
    }
};

const Status = enum { passed, failed, crashed, timeout, memory };

/// What a child writes and its parent reads. It lives in shared memory.
const Slot = extern struct {
    test_index: u32,
    done: u32,
};

const Result = struct {
    job_index: usize,
    status: Status,
    test_index: u32,
    cpu_us: u64,
    wall_us: u64,
    /// The most memory that the child had resident, in bytes.
    peak: u64,
    /// The bytes that the child set. Empty unless the pool records them.
    hits: []const u8,
};

const Running = struct {
    pid: c.pid_t = 0,
    job_index: usize = 0,
    started: Io.Timestamp = .fromNanoseconds(0),
};

/// Runs jobs in forked children, `running.len` at a time.
const Pool = struct {
    /// The next job that no pool has taken. All server processes share it.
    next: *std.atomic.Value(usize),
    init: std.process.Init.Minimal,
    io: Io,
    jobs: []const Job,
    running: []Running,
    slots: []Slot,
    /// `hits_len` bytes for each slot.
    hits: []u8,
    hits_len: usize,
    /// Set for `exec` mode: the path of this binary.
    image: ?[:0]const u8,
    /// One for each test.
    limits: []const Limit = &.{},
    arena: Allocator,
    active_count: usize = 0,

    fn create(
        init: std.process.Init.Minimal,
        io: Io,
        arena: Allocator,
        jobs: []const Job,
        parallel: usize,
        hits_len: usize,
        next: *std.atomic.Value(usize),
    ) !Pool {
        const running = try arena.alloc(Running, @max(parallel, 1));
        @memset(running, .{});

        return .{
            .next = next,
            .init = init,
            .io = io,
            .jobs = jobs,
            .running = running,
            .slots = @ptrCast(@alignCast(try mapShared(running.len * @sizeOf(Slot)))),
            .hits = try mapShared(running.len * @max(hits_len, 1)),
            .hits_len = hits_len,
            .image = null,
            .arena = arena,
        };
    }

    /// The next finished child, or null when no job is left.
    fn wait(pool: *Pool) !?Result {
        while (pool.active_count < pool.running.len) {
            const job_index = pool.next.fetchAdd(1, .monotonic);
            if (job_index >= pool.jobs.len) break;
            try pool.startChild(job_index);
        }
        if (pool.active_count == 0) return null;

        var raw: c_int = 0;
        var usage: c.rusage = undefined;
        const pid = c.wait4(-1, &raw, 0, &usage);
        if (pid < 0) return error.WaitFailed;

        for (pool.running, 0..) |*child, slot_index| {
            if (child.pid != pid) continue;
            return pool.finish(child, slot_index, @bitCast(raw), usage);
        }

        return error.UnknownChild;
    }

    fn startChild(pool: *Pool, job_index: usize) !void {
        const slot_index = for (pool.running, 0..) |child, i| {
            if (child.pid == 0) break i;
        } else return error.NoFreeSlot;

        pool.slots[slot_index] = .{ .test_index = std.math.maxInt(u32), .done = 0 };
        const hits = pool.hits[slot_index * pool.hits_len ..][0..pool.hits_len];
        @memset(hits, 0);

        // Build the arguments before the fork, so that the child only calls `execve`.
        const job = pool.jobs[job_index];
        const argv = if (pool.image) |image| try execArgs(pool.arena, image, job, pool.limits) else null;
        const started = Io.Clock.awake.now(pool.io);
        const pid = c.fork();
        if (pid < 0) return error.ForkFailed;

        if (pid == 0) {
            // A process group of its own, to stop what the test starts.
            _ = c.setpgid(0, 0);
            if (argv) |list| {
                _ = c.execve(list[0].?, list, c.environ);
                c._exit(exit_crash);
            }
            if (pool.hits_len > 0) {
                mutate_rt.hits = hits.ptr;
                mutate_rt.differs = hits.ptr + pool.hits_len / 2;
            }
            runChild(pool.init, job, pool.limits, &pool.slots[slot_index]);
        }

        pool.running[slot_index] = .{ .pid = pid, .job_index = job_index, .started = started };
        pool.active_count += 1;
    }

    fn finish(pool: *Pool, child: *Running, slot_index: usize, raw: u32, usage: c.rusage) Result {
        // A test can start processes. None of them may stay after the test.
        _ = c.kill(-child.pid, .KILL);
        const elapsed = child.started.durationTo(Io.Clock.awake.now(pool.io));
        const slot = pool.slots[slot_index];
        var status = classify(raw);
        // A test can call `exit(0)`. That is not a pass.
        if (status == .passed and slot.done == 0 and pool.image == null) status = .crashed;

        const result: Result = .{
            .job_index = child.job_index,
            .status = status,
            .test_index = slot.test_index,
            .cpu_us = microseconds(usage.utime) + microseconds(usage.stime),
            .wall_us = @intCast(@divTrunc(elapsed.toNanoseconds(), std.time.ns_per_us)),
            .peak = @as(u64, @intCast(usage.maxrss)) * maxrss_unit,
            .hits = pool.hits[slot_index * pool.hits_len ..][0..pool.hits_len],
        };
        child.pid = 0;
        pool.active_count -= 1;

        return result;
    }
};

/// `maxrss` is in bytes on macOS and in KiB on Linux.
const maxrss_unit: u64 = if (builtin.os.tag.isDarwin()) 1 else 1024;

fn microseconds(time: c.timeval) u64 {
    return @as(u64, @intCast(time.sec)) * std.time.us_per_s + @as(u64, @intCast(time.usec));
}

fn classify(raw: u32) Status {
    if (c.W.IFEXITED(raw)) {
        const code = c.W.EXITSTATUS(raw);
        if (code == exit_pass) return .passed;
        if (code == exit_fail) return .failed;
        if (code == exit_memory) return .memory;
        return .crashed;
    }

    const signal = c.W.TERMSIG(raw);
    if (signal == .PROF or signal == .ALRM or signal == .XCPU) return .timeout;

    return .crashed;
}

fn mapShared(len: usize) ![]align(std.heap.page_size_min) u8 {
    return std.posix.mmap(
        null,
        len,
        .{ .READ = true, .WRITE = true },
        .{ .TYPE = .SHARED, .ANONYMOUS = true },
        -1,
        0,
    );
}

/// Runs the tests of one job in this process, and exits with the result.
fn runChild(init: std.process.Init.Minimal, job: Job, limits: []const Limit, slot: *Slot) noreturn {
    prepareChild(job);

    for (job.tests) |test_index| {
        slot.test_index = test_index;
        // Each test has its own limits, so a mutant that hangs costs one test.
        // The CPU limit is exact under load. The wall limit ends a test that sleeps.
        arm(itimer_prof, limits[test_index].cpu_us);
        arm(itimer_real, limits[test_index].wall_us);
        if (!runTest(init, test_index)) c._exit(exit_fail);
    }

    slot.done = 1;
    c._exit(exit_pass);
}

fn prepareChild(job: Job) void {
    quiet = true;

    const null_fd = c.open("/dev/null", .{ .ACCMODE = .RDWR }, @as(c.mode_t, 0));
    if (null_fd >= 0) {
        for (0..3) |fd| _ = c.dup2(null_fd, @intCast(fd));
    }

    if (std.Thread.spawn(.{}, watchMemory, .{job.memory})) |watcher| watcher.detach() else |_| {}

    mutate_rt.active = job.mutant;
}

const Itimerval = extern struct { interval: c.timeval, value: c.timeval };
extern "c" fn setitimer(which: c_int, new_value: *const Itimerval, old_value: ?*Itimerval) c_int;
const itimer_real = 0;
const itimer_prof = 2;

fn arm(which: c_int, time_us: u64) void {
    const value: Itimerval = .{
        .interval = .{ .sec = 0, .usec = 0 },
        .value = .{
            .sec = @intCast(time_us / std.time.us_per_s),
            .usec = @intCast(time_us % std.time.us_per_s),
        },
    };
    _ = setitimer(which, &value, null);
}

/// macOS does not enforce a memory limit from `setrlimit`, so a thread looks.
fn watchMemory(memory_max: u64) void {
    const pid = c.getpid();

    // The other end of this loop is the end of the process, which takes the thread.
    while (memory.footprint(pid) <= memory_max) {
        const pause: c.timespec = .{ .sec = 0, .nsec = 5 * std.time.ns_per_ms };
        _ = c.nanosleep(&pause, null);
    }
    c._exit(exit_memory);
}

/// What the server processes run.
const Batch = struct {
    jobs: []const Job,
    /// The most children at the same time, in all server processes.
    parallel: usize,
    /// The bytes that each child can mark. 0 when no marks are necessary.
    hits_len: usize,
    /// Set for `exec` mode: the path of this binary.
    image: ?[:0]const u8,
    /// One for each test.
    limits: []const Limit,
};

/// Writes the line of one result.
const WriteLine = fn (out: *Io.Writer, job: Job, result: Result) Io.Writer.Error!void;

/// Runs `batch`, and writes a line for each result to the file `path`.
///
/// One process starts one child at a time. With many CPUs, the time of `fork` then
/// limits the speed, so several server processes take the jobs from one counter.
fn serve(
    init: std.process.Init.Minimal,
    io: Io,
    arena: Allocator,
    batch: Batch,
    path: []const u8,
    comptime writeLine: WriteLine,
) !void {
    const counter: *std.atomic.Value(usize) = @ptrCast(@alignCast(try mapShared(@sizeOf(usize))));
    const count = @max(1, batch.parallel / 2);
    const pids = try arena.alloc(c.pid_t, if (count > 1) count else 0);
    const parts = try arena.alloc([]const u8, pids.len);
    var started: usize = 0;

    while (started < pids.len) : (started += 1) {
        parts[started] = try std.fmt.allocPrint(arena, "{s}.{d}", .{ path, started });
        // The first servers get the rest of the division.
        const share = batch.parallel / count + @intFromBool(started < batch.parallel % count);
        const pid = c.fork();
        // The other servers take the jobs of one that did not start.
        if (pid < 0) break;
        if (pid == 0) {
            serveHere(init, io, arena, batch, share, counter, parts[started], writeLine) catch |err| {
                // lint:allow debug_print: the runner has no other output
                std.debug.print("mutate runner: {t}\n", .{err});
                c._exit(exit_crash);
            };
            c._exit(exit_pass);
        }
        pids[started] = pid;
    }
    if (started == 0) return serveHere(init, io, arena, batch, batch.parallel, counter, path, writeLine);

    var failed = false;
    for (pids[0..started]) |pid| {
        var status: c_int = 0;
        if (c.waitpid(pid, &status, 0) != pid or status != exit_pass) failed = true;
    }
    if (failed) return error.ServerFailed;

    try joinParts(io, arena, path, parts[0..started]);
}

/// Runs jobs in this process, `parallel` at a time, until the counter has no more.
fn serveHere(
    init: std.process.Init.Minimal,
    io: Io,
    arena: Allocator,
    batch: Batch,
    parallel: usize,
    counter: *std.atomic.Value(usize),
    path: []const u8,
    comptime writeLine: WriteLine,
) !void {
    var pool: Pool = try .create(init, io, arena, batch.jobs, parallel, batch.hits_len, counter);
    pool.image = batch.image;
    pool.limits = batch.limits;
    const file = try Io.Dir.cwd().createFile(io, path, .{});
    defer file.close(io);
    var buffer: [4096]u8 = undefined;
    var writer = file.writerStreaming(io, &buffer);

    while (try pool.wait()) |result| try writeLine(&writer.interface, batch.jobs[result.job_index], result);
    try writer.interface.flush();
}

/// Writes the files of the server processes into one file.
fn joinParts(io: Io, arena: Allocator, path: []const u8, parts: []const []const u8) !void {
    const file = try Io.Dir.cwd().createFile(io, path, .{});
    defer file.close(io);
    var buffer: [4096]u8 = undefined;
    var writer = file.writerStreaming(io, &buffer);

    for (parts) |part| {
        const text = try Io.Dir.cwd().readFileAlloc(io, part, arena, .limited(plan_bytes_max));
        try writer.interface.writeAll(text);
        try Io.Dir.cwd().deleteFile(io, part);
    }
    try writer.interface.flush();
}

fn record(init: std.process.Init.Minimal, io: Io, arena: Allocator, args: []const [:0]const u8) !void {
    if (args.len != 4) std.process.fatal("usage: record <out> <mutant_count> <parallel> <memory>", .{});
    const mutant_count = try std.fmt.parseInt(usize, args[1], 10);
    const parallel = try std.fmt.parseInt(usize, args[2], 10);
    const memory_max = try std.fmt.parseInt(u64, args[3], 10);

    // Job `i` runs test `i`.
    const test_count = builtin.test_functions.len;
    const indices = try arena.alloc(u32, test_count);
    const jobs = try arena.alloc(Job, test_count);
    const limits = try arena.alloc(Limit, test_count);
    @memset(limits, .{ .cpu_us = 60_000_000, .wall_us = 120_000_000 });
    for (jobs, indices, 0..) |*job, *index, i| {
        index.* = @intCast(i);
        job.* = .{ .mutant = 0, .memory = memory_max, .tests = index[0..1] };
    }

    // Each job has one byte per mutant for `hits`, then one for `differs`.
    const batch: Batch = .{
        .jobs = jobs,
        .parallel = parallel,
        .hits_len = 2 * mutant_count,
        .image = null,
        .limits = limits,
    };
    try serve(init, io, arena, batch, args[0], writeRecord);
}

fn writeRecord(out: *Io.Writer, job: Job, result: Result) Io.Writer.Error!void {
    const test_index = job.tests[0];
    try out.print("{d} {t} {d} {d} {d}", .{
        test_index, result.status, result.cpu_us, result.wall_us, result.peak,
    });
    try writeRuns(out, result.hits);
    try out.print("\t{s}\n", .{builtin.test_functions[test_index].name});
}

/// The IDs that the test reaches, as runs: `first` or `first:last`. A `-` before a
/// run: the test reaches them, but no value differs. A list of each ID gets too large
/// in a large project.
fn writeRuns(out: *Io.Writer, marks: []const u8) Io.Writer.Error!void {
    const reached = marks[0 .. marks.len / 2];
    const differs = marks[marks.len / 2 ..];
    var id: usize = 0;

    while (id < reached.len) : (id += 1) {
        if (reached[id] == 0) continue;
        const first = id;
        while (id + 1 < reached.len and reached[id + 1] != 0 and differs[id + 1] == differs[first]) id += 1;

        const sign: []const u8 = if (differs[first] == 0) "-" else "";
        try out.print(" {s}{d}", .{ sign, first });
        if (id > first) try out.print(":{d}", .{id});
    }
}

fn runPlan(
    init: std.process.Init.Minimal,
    io: Io,
    arena: Allocator,
    args: []const [:0]const u8,
    image: ?[:0]const u8,
) !void {
    if (args.len != 3) std.process.fatal("usage: run <plan> <out> <parallel>", .{});
    const text = try Io.Dir.cwd().readFileAlloc(io, args[0], arena, .limited(plan_bytes_max));
    const parallel = try std.fmt.parseInt(usize, args[2], 10);
    const plan = try parsePlan(arena, text);

    const batch: Batch = .{
        .jobs = plan.jobs,
        .parallel = parallel,
        .hits_len = 0,
        .image = image,
        .limits = plan.limits,
    };
    try serve(init, io, arena, batch, args[1], writeRun);
}

fn writeRun(out: *Io.Writer, job: Job, result: Result) Io.Writer.Error!void {
    try out.print("{d} {t} {d} {d} {d}\n", .{
        job.mutant, result.status, result.test_index, result.cpu_us, result.wall_us,
    });
}

const Plan = struct { limits: []const Limit, jobs: []const Job };

/// Line 1 has the limits of each test, as `cpu_us/wall_us`. Each other line is a job:
/// `<mutant> <memory> <test>...`.
fn parsePlan(arena: Allocator, text: []const u8) !Plan {
    var lines = std.mem.splitScalar(u8, text, '\n');
    var limits: std.ArrayList(Limit) = .empty;
    var fields = std.mem.tokenizeScalar(u8, lines.first(), ' ');
    while (fields.next()) |field| try limits.append(arena, try .parse(field));

    var jobs: std.ArrayList(Job) = .empty;
    while (lines.next()) |line| {
        fields = std.mem.tokenizeScalar(u8, line, ' ');
        const mutant = try std.fmt.parseInt(u32, fields.next() orelse continue, 10);
        const memory_max = try std.fmt.parseInt(u64, fields.next() orelse return error.BadPlan, 10);

        var tests: std.ArrayList(u32) = .empty;
        while (fields.next()) |field| {
            const test_index = try std.fmt.parseInt(u32, field, 10);
            if (test_index >= limits.items.len) return error.BadPlan;
            try tests.append(arena, test_index);
        }

        try jobs.append(arena, .{ .mutant = mutant, .memory = memory_max, .tests = tests.items });
    }

    return .{ .limits = limits.items, .jobs = jobs.items };
}

fn execArgs(arena: Allocator, image: [:0]const u8, job: Job, limits: []const Limit) ![*:null]?[*:0]const u8 {
    var argv: std.ArrayList(?[*:0]const u8) = .empty;
    try argv.append(arena, image.ptr);
    try argv.append(arena, "one");
    for ([_]u64{ job.mutant, job.memory }) |number| {
        try argv.append(arena, (try std.fmt.allocPrintSentinel(arena, "{d}", .{number}, 0)).ptr);
    }
    for (job.tests) |test_index| {
        const values = .{ test_index, limits[test_index].cpu_us, limits[test_index].wall_us };
        try argv.append(arena, (try std.fmt.allocPrintSentinel(arena, "{d}/{d}/{d}", values, 0)).ptr);
    }

    return (try argv.toOwnedSliceSentinel(arena, null)).ptr;
}

fn runOne(init: std.process.Init.Minimal, arena: Allocator, args: []const [:0]const u8) !void {
    if (args.len < 2) std.process.fatal("usage: one <mutant> <memory> <test/cpu_us/wall_us>...", .{});

    const tests = try arena.alloc(u32, args.len - 2);
    const limits = try arena.alloc(Limit, builtin.test_functions.len);
    for (tests, args[2..]) |*test_index, arg| {
        const slash = std.mem.findScalar(u8, arg, '/') orelse return error.BadPlan;
        test_index.* = try std.fmt.parseInt(u32, arg[0..slash], 10);
        limits[test_index.*] = try .parse(arg[slash + 1 ..]);
    }

    var slot: Slot = .{ .test_index = 0, .done = 0 };
    runChild(init, .{
        .mutant = try std.fmt.parseInt(u32, args[0], 10),
        .memory = try std.fmt.parseInt(u64, args[1], 10),
        .tests = tests,
    }, limits, &slot);
}
