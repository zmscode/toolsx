//! Tells on standard error what `toolsx bench` does. On a terminal, one line
//! changes while a program runs. In a pipe, it writes a line from time to time.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const stdx = @import("stdx");
const measure = @import("measure.zig");
const report = @import("report.zig");
const style = @import("../style.zig");

const Terminal = stdx.Io.Terminal;
const draw = Terminal.draw;

/// The time between two drawings of the line.
const draw_interval: Io.Duration = .fromMilliseconds(100);
/// A pipe gets a line at this interval, so that a long run does not look stuck.
const pipe_interval_ns = 10 * std.time.ns_per_s;
/// A run is slow when it passes this time and this multiple of the usual time.
const slow_ns = 10 * std.time.ns_per_s;
const slow_factor = 3;

/// What the tool does at this time.
pub const Phase = enum { export_files, build, compile, warmup, measure };

/// The work that is in progress.
pub const Current = struct {
    phase: Phase,
    name: []const u8,
    /// The benchmark of a run. Null for other work.
    benchmark_index: ?u32 = null,
    run_number: ?u32 = null,
    /// Null when the number of runs is not known.
    run_count: ?u32 = null,
};

/// The mean time of the runs of one benchmark.
const Usual = struct { total_ns: u64 = 0, count: u64 = 0 };

/// The state that the measurement and the drawing task share.
pub const Progress = struct {
    io: Io,
    mode: Io.Terminal.Mode,
    /// A terminal that the measured program does not write to.
    live: bool,
    usual: []Usual,
    /// The number of runs. Null when it is not known.
    step_count: ?usize,
    done_count: usize = 0,
    start: Io.Timestamp,
    run_start: Io.Timestamp,
    current: ?Current = null,
    /// When a pipe got its last line.
    last_line_ns: u64 = 0,
    slow_told: bool = false,
    frame: usize = 0,
    mutex: Io.Mutex = .init,
    task: ?Io.Future(void) = null,

    pub fn init(
        /// Owns the memory of the progress.
        arena: Allocator,
        io: Io,
        /// The colour mode of standard error.
        mode: Io.Terminal.Mode,
        benchmark_count: usize,
        step_count: ?usize,
        /// The measured program writes to the terminal too.
        shared_output: bool,
    ) !Progress {
        const usual = try arena.alloc(Usual, benchmark_count);
        @memset(usual, .{});
        const now: Io.Timestamp = .now(io, .awake);

        return .{
            .io = io,
            .mode = mode,
            .live = !shared_output and try Io.File.stderr().isTty(io),
            .usual = usual,
            .step_count = step_count,
            .start = now,
            .run_start = now,
        };
    }

    /// Starts the task that draws. Without threads, the line changes only
    /// between runs.
    pub fn startDrawing(progress: *Progress) void {
        progress.task = progress.io.concurrent(drawLoop, .{progress}) catch null;
    }

    /// Stops the task and removes the line.
    pub fn stop(progress: *Progress) void {
        if (progress.task) |*task| task.cancel(progress.io);
        progress.task = null;
        // The report follows, so a failed write has no better place to go.
        if (progress.live) progress.clearLine() catch {};
    }

    pub fn started(progress: *Progress, current: Current) !void {
        progress.mutex.lockUncancelable(progress.io);
        defer progress.mutex.unlock(progress.io);
        const new_phase = if (progress.current) |last| last.phase != current.phase else true;
        progress.current = current;
        progress.run_start = .now(progress.io, .awake);
        progress.slow_told = false;
        if (progress.live) return progress.drawLine();
        if (new_phase) try progress.writeLine(current);
    }

    pub fn finished(progress: *Progress, benchmark_index: u32, wall_ns: u64) !void {
        progress.mutex.lockUncancelable(progress.io);
        defer progress.mutex.unlock(progress.io);
        progress.usual[benchmark_index].total_ns += wall_ns;
        progress.usual[benchmark_index].count += 1;
        progress.done_count += 1;
    }

    pub fn failed(progress: *Progress, name: []const u8, failure: measure.Failure) !void {
        progress.mutex.lockUncancelable(progress.io);
        defer progress.mutex.unlock(progress.io);
        progress.done_count += 1;
        var buffer: [512]u8 = undefined;
        var writer = Io.File.stderr().writerStreaming(progress.io, &buffer);
        const terminal: Io.Terminal = .{ .writer = &writer.interface, .mode = progress.mode };
        if (progress.live) try progress.clearLine();
        try style.print(terminal, .failure, "error:", .{});
        try writer.interface.print(" {s} ", .{name});
        try report.writeFailure(&writer.interface, failure);
        try writer.interface.writeByte('\n');
        try writer.interface.flush();
    }

    fn drawLoop(progress: *Progress) void {
        // The caller cancels this task, which ends the sleep and the loop.
        while (progress.io.sleep(draw_interval, .awake)) {
            progress.mutex.lockUncancelable(progress.io);
            defer progress.mutex.unlock(progress.io);
            // A line of progress that cannot be written does not stop the work.
            progress.tick() catch {};
        } else |err| switch (err) {
            error.Canceled => {},
        }
    }

    fn tick(progress: *Progress) !void {
        const current = progress.current orelse return;
        progress.frame += 1;
        const run_ns = progress.since(progress.run_start);
        const index = current.benchmark_index;
        if (!progress.slow_told and index != null and progress.isSlow(index.?, run_ns)) {
            progress.slow_told = true;
            if (!progress.live) try progress.writeLine(current);
        }
        if (progress.live) return progress.drawLine();
        if (progress.since(progress.start) - progress.last_line_ns >= pipe_interval_ns) {
            try progress.writeLine(current);
        }
    }

    fn isSlow(progress: *const Progress, benchmark_index: u32, run_ns: u64) bool {
        const usual = progress.usual[benchmark_index];
        if (usual.count == 0) return run_ns >= slow_ns;

        return run_ns >= slow_ns and run_ns >= slow_factor * (usual.total_ns / usual.count);
    }

    fn since(progress: *const Progress, from: Io.Timestamp) u64 {
        return @intCast(@max(from.durationTo(.now(progress.io, .awake)).nanoseconds, 0));
    }

    /// Draws over the line. It is cut to the window, so that it never wraps.
    fn drawLine(progress: *Progress) !void {
        const current = progress.current orelse return;
        var text_buffer: [1024]u8 = undefined;
        var text: Io.Writer = .fixed(&text_buffer);
        // A text that is longer than the buffer is cut, as a long line is.
        progress.describe(&text, current) catch {};
        const window = try Terminal.windowSizeOr(progress.io, .stderr(), .standard);

        var buffer: [1024]u8 = undefined;
        var writer = Io.File.stderr().writerStreaming(progress.io, &buffer);
        var line: draw.LiveLine = .init(.{ .writer = &writer.interface, .mode = progress.mode }, .{
            .width = window.columns,
            .is_enabled = true,
        });
        try line.set("{s} {s}", .{ draw.Spinner.dots.frame(progress.frame), text.buffered() });
    }

    fn clearLine(progress: *Progress) !void {
        var buffer: [16]u8 = undefined;
        var writer = Io.File.stderr().writerStreaming(progress.io, &buffer);
        var line: draw.LiveLine = .init(.{ .writer = &writer.interface, .mode = progress.mode }, .{
            .width = 0,
            .is_enabled = true,
        });
        // A new line does not know that an earlier one shows.
        line.is_shown = true;
        try line.clear();
    }

    fn writeLine(progress: *Progress, current: Current) !void {
        progress.last_line_ns = progress.since(progress.start);
        var buffer: [1024]u8 = undefined;
        var writer = Io.File.stderr().writerStreaming(progress.io, &buffer);
        try progress.describe(&writer.interface, current);
        try writer.interface.writeByte('\n');
        try writer.interface.flush();
    }

    fn describe(progress: *const Progress, writer: *Io.Writer, current: Current) !void {
        const phase = if (current.phase == .export_files) "export" else @tagName(current.phase);
        try writer.print("{s: <7}  {s}  ", .{ phase, current.name });
        if (current.run_number) |number| {
            try writer.print("run {d}", .{number});
            if (current.run_count) |count| try writer.print("/{d}", .{count});
            try writer.writeAll("  ");
        }
        const elapsed_ns = progress.since(progress.start);
        try report.writeTime(writer, @floatFromInt(elapsed_ns));
        try writer.writeAll(" elapsed");
        try progress.describeLeft(writer, elapsed_ns);
        if (progress.slow_told) {
            try writer.writeAll("  slow: this run takes ");
            try report.writeTime(writer, @floatFromInt(progress.since(progress.run_start)));
        }
    }

    fn describeLeft(progress: *const Progress, writer: *Io.Writer, elapsed_ns: u64) !void {
        const step_count = progress.step_count orelse return;
        if (progress.done_count == 0) return;
        const left = step_count -| progress.done_count;
        try writer.writeAll(", about ");
        try report.writeTime(writer, @floatFromInt(elapsed_ns / progress.done_count * left));
        try writer.writeAll(" left");
    }
};
