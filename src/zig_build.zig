//! Runs a step of the project with `zig build --verbose`, which prints each command
//! before it runs it, and reads the compile commands of the test programs.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

/// The start of each line with a command.
const verbose_prefix = "info(verbose): ";

/// The largest argument file that the tool reads. Zig puts a long list of
/// arguments in a file.
const args_file_bytes_max = 64 * 1024 * 1024;

/// One compile command.
pub const Command = struct {
    /// The directory it runs in. Null for the project directory.
    cwd: ?[]const u8 = null,
    /// The program and its arguments.
    argv: []const []const u8,
};

/// What `zig build` did.
pub const Result = struct {
    /// The compile commands of the test programs.
    commands: []const Command,
    /// True when `zig build` passed.
    passed: bool,
};

/// One module of a compile command.
pub const Module = struct {
    /// The name after `-M`.
    name: []const u8,
    /// Its root file, or null when it has none.
    path: ?[]const u8,
    /// The values of the `--dep` arguments before it.
    imports: []const []const u8,
};

/// One word of a command line.
pub const Word = struct {
    /// The word without the quotes.
    text: []const u8,
    /// True when it starts with a quote, so it is not a `NAME=value` setting.
    quoted: bool,
};

/// Runs `zig build <step>`, writes its output without the commands, and returns
/// the compile commands of the test programs.
pub fn run(
    /// Memory for the result.
    arena: Allocator,
    /// Memory for the output of `zig build`.
    gpa: Allocator,
    /// The system interface.
    io: Io,
    /// The compiler.
    zig: []const u8,
    /// The step, such as `test`.
    step: []const u8,
    /// More arguments for `zig build`.
    extra: []const [:0]const u8,
) !Result {
    var argv: std.ArrayList([]const u8) = .empty;
    try argv.appendSlice(arena, &.{ zig, "build", step, "--verbose" });
    for (extra) |arg| try argv.append(arena, arg);

    const output = try std.process.run(gpa, io, .{ .argv = argv.items });
    defer gpa.free(output.stdout);
    defer gpa.free(output.stderr);
    try Io.File.stdout().writeStreamingAll(io, output.stdout);

    return .{
        .commands = try readCommands(arena, io, output.stderr),
        .passed = output.term == .exited and output.term.exited == 0,
    };
}

/// Reads the test commands in the error output of `zig build`, and writes each
/// other line.
fn readCommands(arena: Allocator, io: Io, output: []const u8) ![]const Command {
    var commands: std.ArrayList(Command) = .empty;
    var lines = std.mem.splitScalar(u8, output, '\n');

    while (lines.next()) |line| {
        const plain = try withoutColour(arena, line);
        if (!std.mem.startsWith(u8, plain, verbose_prefix)) {
            // The text after the last newline is empty.
            if (lines.peek() == null and line.len == 0) continue;
            try Io.File.stderr().writeStreamingAll(io, line);
            try Io.File.stderr().writeStreamingAll(io, "\n");
            continue;
        }
        const command = try parseLine(arena, try arena.dupe(u8, plain)) orelse continue;
        if (!isTestCompile(command.argv)) continue;
        try commands.append(arena, try expandFiles(arena, io, command));
    }

    return commands.items;
}

/// `line` without its colour codes. With `CLICOLOR_FORCE`, `zig` colours the start
/// of its `--verbose` lines, also in a pipe.
pub fn withoutColour(arena: Allocator, line: []const u8) Allocator.Error![]const u8 {
    if (std.mem.findScalar(u8, line, '\x1b') == null) return line;

    var plain: std.ArrayList(u8) = .empty;
    var parts = std.mem.splitSequence(u8, line, "\x1b[");
    try plain.appendSlice(arena, parts.first());
    while (parts.next()) |part| {
        // A code ends at its first byte from `@` to `~`.
        var end: usize = 0;
        while (end < part.len and (part[end] < '@' or part[end] > '~')) end += 1;
        try plain.appendSlice(arena, part[@min(end + 1, part.len)..]);
    }

    return plain.items;
}

/// Reads a line such as `info(verbose): cd dir && NAME=value zig test ..`. Returns
/// null for a line without a command.
pub fn parseLine(
    /// Memory for the result.
    arena: Allocator,
    /// One line of the output. The result can point into it.
    line: []const u8,
) Allocator.Error!?Command {
    var text = std.mem.cutPrefix(u8, line, verbose_prefix) orelse return null;
    var cwd: ?[]const u8 = null;
    if (std.mem.cutPrefix(u8, text, "cd ")) |rest| {
        const at = std.mem.find(u8, rest, " && ") orelse return null;
        cwd = rest[0..at];
        text = rest[at + " && ".len ..];
    }

    const words = try splitWords(arena, text);
    var start: usize = 0;
    // The environment settings come before the program.
    while (start < words.len and !words[start].quoted and isSetting(words[start].text)) start += 1;
    if (start == words.len) return null;

    const argv = try arena.alloc([]const u8, words.len - start);
    for (argv, words[start..]) |*arg, word| arg.* = word.text;

    return .{ .cwd = cwd, .argv = argv };
}

/// The words of a command line, without the shell quotes that Zig writes.
pub fn splitWords(
    /// Memory for the result.
    arena: Allocator,
    /// The words, with spaces or newlines between them.
    text: []const u8,
) Allocator.Error![]const Word {
    var words: std.ArrayList(Word) = .empty;
    var index: usize = 0;

    while (index < text.len) {
        if (text[index] == ' ' or text[index] == '\n') {
            index += 1;
            continue;
        }
        const quoted_start = text[index] == '"';
        var bytes: std.ArrayList(u8) = .empty;
        index = try readWord(arena, text, index, &bytes);
        try words.append(arena, .{ .text = bytes.items, .quoted = quoted_start });
    }

    return words.items;
}

/// Adds the word at `start` to `bytes`, and returns the index after it.
fn readWord(
    arena: Allocator,
    text: []const u8,
    start: usize,
    bytes: *std.ArrayList(u8),
) Allocator.Error!usize {
    var quoted = false;
    var index = start;

    while (index < text.len) : (index += 1) {
        const byte = text[index];
        if (byte == '"') {
            quoted = !quoted;
            continue;
        }
        if (!quoted and (byte == ' ' or byte == '\n')) break;
        if (quoted and byte == '\\' and index + 1 < text.len) {
            const escape = readEscape(text[index + 1 ..]);
            try bytes.append(arena, escape.byte);
            index += escape.len;
            continue;
        }
        try bytes.append(arena, byte);
    }

    return index;
}

const Escape = struct { byte: u8, len: usize };

/// The byte of an escape after its `\`, and the number of bytes it uses.
fn readEscape(text: []const u8) Escape {
    if (text.len >= 3 and isOctal(text[0]) and isOctal(text[1]) and isOctal(text[2])) {
        const value = (text[0] - '0') *% 64 +% (text[1] - '0') *% 8 +% (text[2] - '0');

        return .{ .byte = value, .len = 3 };
    }
    const byte: u8 = switch (text[0]) {
        'a' => 7,
        'b' => 8,
        't' => '\t',
        'n' => '\n',
        'v' => 11,
        'f' => 12,
        'r' => '\r',
        'E' => 27,
        // lint:allow switch_else: the other bytes stand for themselves.
        else => text[0],
    };

    return .{ .byte = byte, .len = 1 };
}

fn isOctal(byte: u8) bool {
    return byte >= '0' and byte <= '7';
}

/// True for `NAME=value`.
fn isSetting(word: []const u8) bool {
    const at = std.mem.findScalar(u8, word, '=') orelse return false;
    if (at == 0 or std.ascii.isDigit(word[0])) return false;
    for (word[0..at]) |byte| {
        if (!std.ascii.isAlphanumeric(byte) and byte != '_') return false;
    }

    return true;
}

/// True for `zig test ..` and `zig test-obj ..`.
pub fn isTestCompile(argv: []const []const u8) bool {
    if (argv.len < 2) return false;
    if (!std.mem.startsWith(u8, std.fs.path.basename(argv[0]), "zig")) return false;

    return std.mem.eql(u8, argv[1], "test") or std.mem.eql(u8, argv[1], "test-obj");
}

/// Replaces each `@<file>` argument with the arguments in the file.
fn expandFiles(arena: Allocator, io: Io, command: Command) !Command {
    var argv: std.ArrayList([]const u8) = .empty;
    for (command.argv) |arg| {
        const path = std.mem.cutPrefix(u8, arg, "@") orelse {
            try argv.append(arena, arg);
            continue;
        };
        const full = try inDirectory(arena, command.cwd, path);
        const text = try Io.Dir.cwd().readFileAlloc(io, full, arena, .limited(args_file_bytes_max));
        for (try splitWords(arena, text)) |word| try argv.append(arena, word.text);
    }

    return .{ .cwd = command.cwd, .argv = argv.items };
}

/// A path of a command, relative to the project directory.
pub fn inDirectory(arena: Allocator, cwd: ?[]const u8, path: []const u8) Allocator.Error![]const u8 {
    const directory = cwd orelse return path;

    return std.fs.path.resolve(arena, &.{ directory, path });
}

/// The modules of a compile command. The first one is the root module.
pub fn modules(
    /// Memory for the result.
    arena: Allocator,
    /// The program and its arguments.
    argv: []const []const u8,
) Allocator.Error![]const Module {
    var found: std.ArrayList(Module) = .empty;
    var imports: std.ArrayList([]const u8) = .empty;
    var index: usize = 0;

    while (index < argv.len) : (index += 1) {
        const arg = argv[index];
        if (std.mem.eql(u8, arg, "--dep") and index + 1 < argv.len) {
            index += 1;
            try imports.append(arena, argv[index]);
        } else if (std.mem.cutPrefix(u8, arg, "-M")) |module| {
            const cut = std.mem.findScalar(u8, module, '=');
            try found.append(arena, .{
                .name = module[0 .. cut orelse module.len],
                .path = if (cut) |at| module[at + 1 ..] else null,
                .imports = try imports.toOwnedSlice(arena),
            });
        }
    }

    return found.items;
}

/// The root file of the root module, relative to the project directory.
pub fn rootPath(arena: Allocator, command: Command) Allocator.Error!?[]const u8 {
    const found = try modules(arena, command.argv);
    if (found.len == 0) return null;
    const path = found[0].path orelse return null;

    return try inDirectory(arena, command.cwd, path);
}

/// The arguments of a copy of a test compile. The copy uses `runner`, writes the
/// program to `binary`, and runs nothing.
pub fn listArgs(
    /// Memory for the result.
    arena: Allocator,
    /// The arguments of the test compile.
    argv: []const []const u8,
    /// The test runner of the copy.
    runner: []const u8,
    /// Where the copy writes the program.
    binary: []const u8,
) Allocator.Error![]const []const u8 {
    var copy: std.ArrayList([]const u8) = .empty;
    try copy.appendSlice(arena, &.{ argv[0], "test" });
    try appendKept(arena, &copy, argv[2..], &.{ "--test-runner", "--test-cmd" });
    const emit = try std.fmt.allocPrint(arena, "-femit-bin={s}", .{binary});
    try copy.appendSlice(arena, &.{ "--test-runner", runner, "--test-no-exec", emit });

    return copy.items;
}

/// The arguments that build the API pages of a test compile into `directory`.
pub fn docsArgs(
    /// Memory for the result.
    arena: Allocator,
    /// The arguments of the test compile.
    argv: []const []const u8,
    /// The name of the pages.
    name: []const u8,
    /// Where the pages go.
    directory: []const u8,
) Allocator.Error![]const []const u8 {
    var copy: std.ArrayList([]const u8) = .empty;
    try copy.appendSlice(arena, &.{ argv[0], "build-obj" });
    const test_flags = [_][]const u8{ "--test-runner", "--test-cmd", "--test-filter", "--name" };
    try appendKept(arena, &copy, argv[2..], &test_flags);
    const emit = try std.fmt.allocPrint(arena, "-femit-docs={s}", .{directory});
    try copy.appendSlice(arena, &.{ "--name", name, emit, "-fno-emit-bin" });

    return copy.items;
}

/// Appends the arguments that a copy keeps: not the flags that run tests or talk
/// to `zig build`, and not the flags in `dropped` with their values.
fn appendKept(
    arena: Allocator,
    copy: *std.ArrayList([]const u8),
    argv: []const []const u8,
    dropped: []const []const u8,
) Allocator.Error!void {
    var index: usize = 0;
    while (index < argv.len) : (index += 1) {
        const arg = argv[index];
        if (isOneOf(arg, dropped)) {
            index += 1;
        } else if (!isOneOf(arg, &.{ "--listen=-", "--test-no-exec", "--test-cmd-bin", "-fno-emit-bin" }) and
            !std.mem.startsWith(u8, arg, "-femit-bin"))
        {
            try copy.append(arena, arg);
        }
    }
}

fn isOneOf(arg: []const u8, list: []const []const u8) bool {
    for (list) |item| {
        if (std.mem.eql(u8, arg, item)) return true;
    }

    return false;
}

test {
    _ = @import("tests/zig_build_test.zig");
}
