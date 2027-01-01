//! Chooses the mutants to run, and remembers which test caught each mutant.
//! See mutate.md.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const sites = @import("sites.zig");

/// The new lines of each changed file, keyed by its path from the project root.
pub const Changes = std.StringHashMapUnmanaged(std.ArrayList(sites.Lines));

const output_bytes_max = 64 * 1024 * 1024;
const history_bytes_max = 64 * 1024 * 1024;

fn git(arena: Allocator, io: Io, dir: []const u8, args: []const []const u8) ![]const u8 {
    var argv: std.ArrayList([]const u8) = .empty;
    try argv.append(arena, "git");
    try argv.appendSlice(arena, args);

    const result = try std.process.run(arena, io, .{
        .argv = argv.items,
        .cwd = .{ .path = dir },
        .stdout_limit = .limited(output_bytes_max),
    });
    if (result.term != .exited or result.term.exited != 0) {
        std.log.err("git failed: {s}", .{std.mem.sliceTo(result.stderr, '\n')});

        return error.Reported;
    }

    return result.stdout;
}

/// The lines that changed since `ref`, with the uncommitted changes. An untracked
/// file has all its lines.
pub fn changedLines(arena: Allocator, io: Io, dir: []const u8, ref: []const u8) !Changes {
    var changes: Changes = .empty;
    // The settings of the user must not change the prefixes or quote a name.
    // `--end-of-options` stops a `ref` that starts with `-` from being an option.
    const diff = try git(arena, io, dir, &.{
        "-c",            "core.quotePath=false", "diff",            "-U0",        "--no-color",
        "--no-ext-diff", "--src-prefix=a/",      "--dst-prefix=b/", "--relative", "--end-of-options",
        ref,             "--",
    });
    var path: ?[]const u8 = null;
    var lines = std.mem.splitScalar(u8, diff, '\n');

    while (lines.next()) |line| {
        if (std.mem.startsWith(u8, line, "+++ ")) {
            // A name with a space has a tab after it.
            const name = std.mem.cutPrefix(u8, line, "+++ b/");
            path = if (name) |found| std.mem.trimEnd(u8, found, "\t") else null;
            continue;
        }
        const range = hunkLines(line) orelse continue;
        const entry = try changes.getOrPutValue(arena, path orelse continue, .empty);
        try entry.value_ptr.append(arena, range);
    }

    const untracked = try git(arena, io, dir, &.{ "ls-files", "-z", "--others", "--exclude-standard" });
    var names = std.mem.tokenizeScalar(u8, untracked, 0);
    while (names.next()) |name| {
        const entry = try changes.getOrPutValue(arena, name, .empty);
        try entry.value_ptr.append(arena, .{ .first = 1, .last = std.math.maxInt(u32) });
    }

    return changes;
}

/// The new lines of a hunk header: `@@ -1,2 +3,4 @@`. Null when it adds none.
pub fn hunkLines(line: []const u8) ?sites.Lines {
    if (!std.mem.startsWith(u8, line, "@@ ")) return null;
    const plus = std.mem.findScalar(u8, line, '+') orelse return null;
    const end = std.mem.findScalarPos(u8, line, plus, ' ') orelse return null;
    var numbers = std.mem.splitScalar(u8, line[plus + 1 .. end], ',');

    const first = std.fmt.parseInt(u32, numbers.first(), 10) catch return null;
    const count = std.fmt.parseInt(u32, numbers.next() orelse "1", 10) catch return null;
    if (count == 0) return null;

    return .{ .first = first, .last = first + count - 1 };
}

/// True when `mutant` is on one of the lines of `list`, each as `path:line`.
pub fn isListed(list: []const []const u8, path: []const u8, mutant: sites.Mutant) bool {
    for (list) |item| {
        const colon = std.mem.findScalarLast(u8, item, ':') orelse continue;
        const line = std.fmt.parseInt(u32, item[colon + 1 ..], 10) catch continue;
        if (std.mem.eql(u8, item[0..colon], path) and line == mutant.line) return true;
    }

    return false;
}

pub fn isChanged(changes: *const Changes, path: []const u8, mutant: sites.Mutant) bool {
    const ranges = changes.get(path) orelse return false;

    for (ranges.items) |range| {
        if (mutant.line <= range.last and mutant.line_last >= range.first) return true;
    }

    return false;
}

/// A lower value is more useful. Survivors of the first kinds show missing tests.
fn priority(kind: sites.Kind) u8 {
    return switch (kind) {
        .boundary => 0,
        .condition => 1,
        .logic => 2,
        .equality => 3,
        .arithmetic => 4,
        .negation => 5,
        .statement => 6,
        .boolean => 7,
    };
}

/// Keeps one mutant for each line. Mutants of one line often have the same result.
pub fn onePerLine(arena: Allocator, mutants: []const sites.Mutant, deselected: *sites.Ids) !void {
    var best: std.AutoHashMapUnmanaged(u32, sites.Mutant) = .empty;

    for (mutants) |mutant| {
        if (deselected.contains(mutant.id)) continue;
        const entry = try best.getOrPut(arena, mutant.line);
        if (entry.found_existing) {
            const old = entry.value_ptr.*;
            const worse = if (priority(mutant.kind) < priority(old.kind)) old.id else mutant.id;
            try deselected.put(arena, worse, {});
            if (worse == mutant.id) continue;
        }
        entry.value_ptr.* = mutant;
    }
}

/// The test that last caught each mutant. That test runs first the next time.
pub const History = struct {
    tests: std.AutoHashMapUnmanaged(u64, []const u8) = .empty,

    pub fn load(arena: Allocator, io: Io, path: []const u8) !History {
        var history: History = .{};
        const data = Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(history_bytes_max)) catch |err| switch (err) {
            error.FileNotFound => return history,
            else => return err,
        };

        var lines = std.mem.tokenizeScalar(u8, data, '\n');
        while (lines.next()) |line| {
            const tab = std.mem.findScalar(u8, line, '\t') orelse continue;
            const key = std.fmt.parseInt(u64, line[0..tab], 16) catch continue;
            try history.tests.put(arena, key, line[tab + 1 ..]);
        }

        return history;
    }

    pub fn save(history: *const History, arena: Allocator, io: Io, path: []const u8) !void {
        var out: std.Io.Writer.Allocating = .init(arena);
        var entries = history.tests.iterator();
        while (entries.next()) |entry| {
            try out.writer.print("{x}\t{s}\n", .{ entry.key_ptr.*, entry.value_ptr.* });
        }

        try Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = out.written() });
    }
};

/// A key for each mutant that does not change when lines move in the file.
pub fn keys(arena: Allocator, path: []const u8, mutants: []const sites.Mutant) ![]const u64 {
    var seen: std.AutoHashMapUnmanaged(u64, u32) = .empty;
    const result = try arena.alloc(u64, mutants.len);

    for (result, mutants) |*key, mutant| {
        var hash: std.hash.Wyhash = .init(0);
        for ([_][]const u8{ path, @tagName(mutant.kind), mutant.before, mutant.after, mutant.line_text }) |part| {
            hash.update(part);
            hash.update("\x00");
        }
        const same = hash.final();

        // Two equal mutants on equal lines differ by their order in the file.
        const entry = try seen.getOrPutValue(arena, same, 0);
        key.* = std.hash.Wyhash.hash(entry.value_ptr.*, std.mem.asBytes(&same));
        entry.value_ptr.* += 1;
    }

    return result;
}
