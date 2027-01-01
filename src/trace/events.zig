//! Reads the events of a trace file, in the Chrome Trace Event Format.
//!
//! `stdx.trace` writes one event on each line. `stdx.json` parses such a line. For
//! a line that it cannot put in `Line`, and for each other layout, the JSON reader
//! of `std` reads the event field by field.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const Json = std.json.Reader;
const stdx = @import("stdx");

/// The longest name or path, in bytes.
pub const string_bytes_max = 64 * 1024;
/// The longest number, in bytes.
const number_bytes_max = 256;
/// The largest time of an event, in microseconds. It is more than 30 years.
const time_us_max = 1_000_000_000_000_000;
/// The first line of a file from `stdx.trace`.
const header = "{\"traceEvents\":[\n";
/// The longest array start that the JSON reader gets before the rest of a file.
const resume_bytes_max = header.len;

/// The most numbers of one `args` that are read.
pub const series_max = 16;

/// One number of `args`. A counter event has one for each of its values.
pub const Number = struct {
    /// The key in `args`.
    key: []const u8,
    /// Its value.
    value: f64,
};

/// The fields of one event that the summary uses. The strings stay valid only
/// until the next event.
pub const Event = struct {
    phase: ?u8 = null,
    name: ?[]const u8 = null,
    time_ns: ?i64 = null,
    /// The length of a complete event.
    duration_ns: ?i64 = null,
    process_id: ?i128 = null,
    thread_id: ?i128 = null,
    file: ?[]const u8 = null,
    line: u32 = 0,
    /// The numbers of `args`, at most `series_max`.
    numbers: []const Number = &.{},
    /// A field has the wrong type.
    invalid: bool = false,
};

/// A line of `stdx.trace`. The fields are in the order of the keys, which is the
/// fastest for `stdx.json`.
const Line = struct {
    ph: []const u8,
    name: []const u8,
    ts: f64,
    pid: u64,
    tid: u64,
    args: ?struct { file: ?[]const u8 = null, line: ?u32 = null, value: ?f64 = null } = null,
    dur: ?f64 = null,
};

/// The keys of an event that the summary reads.
const Key = enum { ph, name, ts, dur, pid, tid, args };

/// How to read a file.
pub const Mode = enum {
    /// Use `stdx.json` for the files with one event on each line.
    fast,
    /// Use only the JSON reader. The tests compare the two.
    json_only,
};

/// What the file says besides its events.
pub const Footer = struct {
    /// `otherData.dropped_events`, or 0.
    dropped_events: u64 = 0,
    /// `otherData.overwritten_events`, or 0.
    overwritten_events: u64 = 0,
    /// The line where the JSON stops being correct. The events before it were
    /// read. Null for a whole file.
    cut_line: ?u64 = null,
};

pub const ReadError = Allocator.Error || Io.Reader.Error || error{
    /// The text is not JSON, and it holds no event before the error.
    InvalidJson,
    /// The JSON has no array of events.
    NotATrace,
    /// A name, path or number is longer than its limit.
    ValueTooLong,
};

const ParseError = ReadError || error{ SyntaxError, UnexpectedEndOfInput, BufferUnderrun };

/// Reads a whole file and gives each event to `sink`.
///
/// ```zig
/// const footer = try events.read(arena, &reader, .fast, &builder);
/// ```
///
/// `sink` has `add(Event)` and `reject()`, for an item that is not an event.
///
/// Errors:
/// - Those of `ReadError`, and those of `sink.add`.
pub fn read(
    /// Memory for the work. The caller frees it.
    arena: Allocator,
    /// The text of the file.
    input: *Io.Reader,
    mode: Mode,
    /// Gets the events.
    sink: anytype,
) !Footer {
    var parser: Parser(@TypeOf(sink)) = .{
        .arena = arena,
        .input = input,
        .sink = sink,
        .scratch = .init(arena),
        .json = .init(arena, input),
    };
    defer parser.scratch.deinit();
    parser.json.enableDiagnostics(&parser.diagnostics);
    parser.run(mode) catch |err| switch (err) {
        error.SyntaxError, error.UnexpectedEndOfInput, error.BufferUnderrun, error.InvalidJson => {
            if (parser.event_count == 0) return error.InvalidJson;
            parser.footer.cut_line = parser.line_count + parser.diagnostics.getLine();
        },
        // lint:allow switch_else: every other error goes to the caller
        else => |other| return other,
    };

    return parser.footer;
}

fn Parser(comptime Sink: type) type {
    return struct {
        const Self = @This();

        arena: Allocator,
        input: *Io.Reader,
        sink: Sink,
        /// The strings of the current event.
        scratch: std.heap.ArenaAllocator,
        json: Json,
        diagnostics: std.json.Diagnostics = .{},
        footer: Footer = .{},
        /// The events given to `sink`.
        event_count: u64 = 0,
        /// The lines that the line reader read.
        line_count: u64 = 0,

        fn run(parser: *Self, mode: Mode) !void {
            if (mode == .fast) {
                if (try parser.readLines()) |start| return parser.resumeArray(start);
            }

            return parser.readDocument();
        }

        /// Reads the lines that `stdx.trace` writes. Returns null when the file
        /// does not start like one. Else it returns the text that opens the array
        /// again, for the JSON reader to read from the first line not read.
        fn readLines(parser: *Self) !?[]const u8 {
            const first = try parser.peekLine() orelse return null;
            if (!std.mem.eql(u8, first, header)) return null;
            parser.input.toss(first.len);
            parser.line_count = 1;
            var comma = true;
            // Each turn reads one line, so the input limits the loop.
            while (try parser.peekLine()) |line| {
                var text = line[0 .. line.len - 1];
                const has_comma = std.mem.endsWith(u8, text, ",");
                if (has_comma) text = text[0 .. text.len - 1];
                // Without a comma, no other event can come.
                if (!comma or !try parser.readLine(text)) break;
                comma = has_comma;
                parser.input.toss(line.len);
                parser.line_count += 1;
            }

            // The value `0` makes a comma or the end of the array necessary.
            return if (comma) "{\"traceEvents\":[" else "{\"traceEvents\":[0";
        }

        /// The next line with its newline, not yet taken. Null at the end, and for
        /// a line that does not fit the buffer.
        fn peekLine(parser: *Self) Io.Reader.Error!?[]const u8 {
            return parser.input.peekDelimiterInclusive('\n') catch |err| switch (err) {
                error.ReadFailed => error.ReadFailed,
                error.EndOfStream, error.StreamTooLong => null,
            };
        }

        /// Reads the event of one line. Returns false when the line is not a
        /// whole event.
        fn readLine(parser: *Self, text: []const u8) !bool {
            if (!std.mem.startsWith(u8, text, "{") or !std.mem.endsWith(u8, text, "}")) return false;
            _ = parser.scratch.reset(.retain_capacity);
            if (try parser.parseLine(text)) |event| {
                try parser.give(event);
                return true;
            }
            var line: Io.Reader = .fixed(text);
            const whole = parser.json;
            parser.json = .init(parser.scratch.allocator(), &line);
            defer parser.json = whole;
            const event = parser.readEvent() catch |err| switch (err) {
                error.OutOfMemory, error.ValueTooLong => |other| return other,
                // lint:allow switch_else: every other error is a damaged line
                else => {
                    // A line that `stdx.trace` started is damaged, and the next can be whole.
                    if (!std.mem.startsWith(u8, text, "{\"ph\":")) return false;
                    parser.sink.reject();
                    return true;
                },
            };
            // Text after the object, such as a second event, is for the JSON reader.
            const rest = parser.json.peekNextTokenType() catch return false;
            if (rest != .end_of_document) return false;
            try parser.give(event);

            return true;
        }

        /// The event of a line that fits `Line`. Null for each other line, which
        /// the field reader then reads.
        fn parseLine(parser: *Self, text: []const u8) !?Event {
            const memory = parser.scratch.allocator();
            const options: stdx.json.ParseOptions = .{ .dialect = .json, .ignore_unknown_fields = true };
            const line = stdx.json.parseBorrowed(Line, memory, text, options) catch |err| {
                if (err == error.OutOfMemory) return error.OutOfMemory;

                return null;
            };
            if (line.ph.len != 1 or line.name.len > string_bytes_max) return null;
            var event: Event = .{
                .phase = line.ph[0],
                .name = line.name,
                .time_ns = toNanoseconds(line.ts) orelse return null,
                .process_id = line.pid,
                .thread_id = line.tid,
            };
            if (line.dur) |dur| event.duration_ns = toNanoseconds(dur) orelse return null;
            if (line.args) |args| {
                event.file = args.file;
                event.line = args.line orelse 0;
                if (event.file) |path| if (path.len > string_bytes_max) return null;
            }
            if (line.ph[0] == 'C') {
                // The field reader reads a counter with other keys.
                const args = line.args orelse return null;
                const value = args.value orelse return null;
                event.numbers = try memory.dupe(Number, &.{.{ .key = "value", .value = value }});
            }

            return event;
        }

        fn give(parser: *Self, event: Event) !void {
            parser.event_count += 1;
            try parser.sink.add(event);
        }

        /// Reads the rest of a file, from inside its array of events.
        fn resumeArray(parser: *Self, start: []const u8) !void {
            std.debug.assert(start.len <= resume_bytes_max);
            parser.json.scanner.feedInput(start);
            _ = try parser.json.next();
            _ = try parser.nextKey();
            _ = try parser.json.next();
            if (std.mem.endsWith(u8, start, "0")) try parser.skip();
            try parser.readItems();
            try parser.readMembers();
        }

        fn readDocument(parser: *Self) !void {
            switch (try parser.json.peekNextTokenType()) {
                .object_begin => {
                    _ = try parser.json.next();
                    try parser.readMembers();
                },
                // The format also permits an array with no object around it.
                .array_begin => {
                    _ = try parser.json.next();
                    try parser.readItems();
                    if (try parser.json.next() != .end_of_document) return error.InvalidJson;
                },
                // lint:allow switch_else: every other value is not a trace
                else => {
                    try parser.skip();
                    return error.NotATrace;
                },
            }
        }

        /// Reads the members of the file object, and its end. A file that got here
        /// from `stdx.json` has its events already.
        fn readMembers(parser: *Self) !void {
            var found = parser.line_count > 0;
            // Each turn reads one member, so the input limits the loop.
            while (try parser.nextKey()) |key| {
                if (std.mem.eql(u8, key, "traceEvents")) {
                    if (try parser.json.peekNextTokenType() != .array_begin) return parser.reject();
                    _ = try parser.json.next();
                    try parser.readItems();
                    found = true;
                } else if (std.mem.eql(u8, key, "otherData")) {
                    try parser.readOtherData();
                } else try parser.skip();
            }
            if (try parser.json.next() != .end_of_document) return error.InvalidJson;
            if (!found) return error.NotATrace;
        }

        /// The error for a value of the wrong type. Text that is not JSON gives its
        /// own error first.
        fn reject(parser: *Self) ParseError {
            try parser.skip();

            return error.NotATrace;
        }

        /// Reads the events of an array, and its end.
        fn readItems(parser: *Self) !void {
            // Each turn reads one event, so the input limits the loop.
            while (try parser.json.peekNextTokenType() != .array_end) {
                _ = parser.scratch.reset(.retain_capacity);
                if (try parser.json.peekNextTokenType() != .object_begin) {
                    try parser.skip();
                    parser.sink.reject();
                    continue;
                }
                try parser.give(try parser.readEvent());
            }
            _ = try parser.json.next();
        }

        /// Reads a value and drops it. In damaged text no value can be next, and
        /// `std` asserts that one is.
        fn skip(parser: *Self) ParseError!void {
            const next = try parser.json.peekNextTokenType();
            if (next == .object_end or next == .array_end or next == .end_of_document) return error.InvalidJson;
            try parser.json.skipValue();
        }

        /// The next key of the current object, or null at its end.
        fn nextKey(parser: *Self) ParseError!?[]const u8 {
            const token = try parser.json.nextAllocMax(parser.scratch.allocator(), .alloc_always, string_bytes_max);

            // lint:allow switch_else: each other token is the same error
            switch (token) {
                .object_end => return null,
                .allocated_string => |key| return key,
                // lint:allow switch_else: each other token is the same error
                else => return error.InvalidJson,
            }
        }

        fn readEvent(parser: *Self) ParseError!Event {
            var event: Event = .{};
            _ = try parser.json.next();
            while (try parser.nextKey()) |key| {
                const field = std.meta.stringToEnum(Key, key) orelse {
                    try parser.json.skipValue();
                    continue;
                };
                try parser.readField(&event, field);
            }

            return event;
        }

        fn readField(parser: *Self, event: *Event, field: Key) ParseError!void {
            switch (field) {
                .ph => {
                    const phase = try parser.readString(&event.invalid) orelse return;
                    if (phase.len == 1) event.phase = phase[0] else event.invalid = true;
                },
                .name => event.name = try parser.readString(&event.invalid),
                .ts => event.time_ns = try parser.readTime(&event.invalid),
                .dur => event.duration_ns = try parser.readTime(&event.invalid),
                .pid => event.process_id = try parser.readInteger(i128, &event.invalid),
                .tid => event.thread_id = try parser.readInteger(i128, &event.invalid),
                .args => try parser.readArgs(event),
            }
        }

        /// Takes the location and the numbers from `args`. Other tools can put any
        /// value there, so a wrong type only leaves that value out.
        fn readArgs(parser: *Self, event: *Event) ParseError!void {
            if (try parser.json.peekNextTokenType() != .object_begin) return parser.skip();
            _ = try parser.json.next();
            var ignored = false;
            var numbers: std.ArrayList(Number) = .empty;
            while (try parser.nextKey()) |key| {
                if (std.mem.eql(u8, key, "file")) {
                    event.file = try parser.readString(&ignored);
                } else if (try parser.json.peekNextTokenType() == .number) {
                    const text = try parser.readNumber(&ignored) orelse continue;
                    if (std.mem.eql(u8, key, "line")) event.line = std.fmt.parseInt(u32, text, 10) catch 0;
                    // The scanner accepted the text, so `parseFloat` reads it.
                    const value = std.fmt.parseFloat(f64, text) catch unreachable;
                    if (numbers.items.len == series_max or !std.math.isFinite(value)) continue;
                    try numbers.append(parser.scratch.allocator(), .{ .key = key, .value = value });
                } else try parser.skip();
            }
            event.numbers = numbers.items;
        }

        /// The next value, when it is a string. Else it sets `invalid`.
        fn readString(parser: *Self, invalid: *bool) ParseError!?[]const u8 {
            if (try parser.json.peekNextTokenType() != .string) {
                try parser.skip();
                invalid.* = true;

                return null;
            }
            const memory = parser.scratch.allocator();
            const token = try parser.json.nextAllocMax(memory, .alloc_always, string_bytes_max);

            return token.allocated_string;
        }

        /// The text of the next value, when it is a number. Else it sets `invalid`.
        fn readNumber(parser: *Self, invalid: *bool) ParseError!?[]const u8 {
            if (try parser.json.peekNextTokenType() != .number) {
                try parser.skip();
                invalid.* = true;

                return null;
            }
            const memory = parser.scratch.allocator();
            const token = try parser.json.nextAllocMax(memory, .alloc_if_needed, number_bytes_max);

            // lint:allow switch_else: each other token is the same error
            return switch (token) {
                .number, .allocated_number => |text| text,
                // lint:allow switch_else: each other token is the same error
                else => error.InvalidJson,
            };
        }

        fn readInteger(parser: *Self, comptime T: type, invalid: *bool) ParseError!?T {
            const text = try parser.readNumber(invalid) orelse return null;

            return std.fmt.parseInt(T, text, 10) catch {
                invalid.* = true;

                return null;
            };
        }

        /// A time in microseconds, as nanoseconds.
        fn readTime(parser: *Self, invalid: *bool) ParseError!?i64 {
            const text = try parser.readNumber(invalid) orelse return null;
            // The scanner accepted the text, so it is a number that `parseFloat` reads.
            const us = std.fmt.parseFloat(f64, text) catch unreachable;

            return toNanoseconds(us) orelse {
                invalid.* = true;

                return null;
            };
        }

        fn readOtherData(parser: *Self) ParseError!void {
            if (try parser.json.peekNextTokenType() != .object_begin) return parser.skip();
            _ = try parser.json.next();
            while (try parser.nextKey()) |key| {
                const count = if (std.mem.eql(u8, key, "dropped_events"))
                    &parser.footer.dropped_events
                else if (std.mem.eql(u8, key, "overwritten_events"))
                    &parser.footer.overwritten_events
                else {
                    try parser.skip();
                    continue;
                };
                var invalid = false;
                const value = try parser.readInteger(u64, &invalid);
                // A count that cannot be read can hide lost events.
                count.* = value orelse return error.NotATrace;
            }
        }
    };
}

/// A time in microseconds, as nanoseconds. Null for a time that is too large.
fn toNanoseconds(us: f64) ?i64 {
    if (!(@abs(us) <= time_us_max)) return null;

    return @intFromFloat(@round(us * std.time.ns_per_us));
}
