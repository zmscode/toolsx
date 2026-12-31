//! The project that a command checks. Its directory is the current directory.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Ast = std.zig.Ast;
const Io = std.Io;
const Zoir = std.zig.Zoir;

/// The largest `build.zig.zon` that the tool reads.
const manifest_bytes_max = 1024 * 1024;

/// The directories with build output and code from other projects. The tools do
/// not check them.
pub const skipped_directories = [_][]const u8{ ".zig-cache", "zig-out", "zig-pkg", "vendor" };

/// The files that make a directory a project that `toolsx` works on.
const project_files = [_][]const u8{ "build.zig", "build.zig.zon" };

/// The first of `build.zig` and `build.zig.zon` that `directory` does not have.
/// Null when it has both.
pub fn missingFile(io: Io, directory: Io.Dir) ?[]const u8 {
    for (project_files) |name| {
        directory.access(io, name, .{}) catch return name;
    }

    return null;
}

/// Tells if `path` is one of `excluded`, or is inside one.
pub fn isExcluded(path: []const u8, excluded: []const []const u8) bool {
    for (excluded) |entry| {
        const relative = std.mem.cutPrefix(u8, entry, "./") orelse entry;
        const prefix = std.mem.trimEnd(u8, relative, "/");
        if (!std.mem.startsWith(u8, path, prefix)) continue;
        if (path.len == prefix.len or path[prefix.len] == '/') return true;
    }

    return false;
}

/// The parts of `build.zig.zon` that the tools use.
pub const Manifest = struct {
    /// The name of the package. Null when there is no manifest.
    name: ?[]const u8 = null,
    /// The `.paths` of the package. Empty when there is no manifest.
    paths: []const []const u8 = &.{},
};

/// Why a manifest cannot be read.
pub const ManifestError = Allocator.Error || error{InvalidManifest};

/// Reads `build.zig.zon`, if there is one.
pub fn readManifest(arena: Allocator, io: Io) !Manifest {
    const source = Io.Dir.cwd().readFileAllocOptions(
        io,
        "build.zig.zon",
        arena,
        .limited(manifest_bytes_max),
        .of(u8),
        0,
    ) catch |err| {
        if (err == error.FileNotFound) return .{};

        return err;
    };

    return parseManifest(arena, source);
}

/// Finds the name and the paths in the text of a manifest.
pub fn parseManifest(
    /// Memory for the result and the work.
    arena: Allocator,
    /// The text of a `build.zig.zon`.
    source: [:0]const u8,
) ManifestError!Manifest {
    const tree = try Ast.parse(arena, source, .{ .mode = .zon });
    const zoir = try std.zig.ZonGen.generate(arena, tree, .{});
    if (zoir.hasCompileErrors()) return error.InvalidManifest;

    const root = Zoir.Node.Index.root.get(&zoir);
    if (root != .struct_literal) return error.InvalidManifest;

    var manifest: Manifest = .{};
    const fields = root.struct_literal;
    for (fields.names, 0..) |field, index| {
        const name = field.get(&zoir);
        const value = fields.vals.at(@intCast(index)).get(&zoir);
        if (std.mem.eql(u8, name, "name") and value == .enum_literal) {
            manifest.name = try arena.dupe(u8, value.enum_literal.get(&zoir));
        }
        if (std.mem.eql(u8, name, "paths") and value == .array_literal) {
            manifest.paths = try strings(arena, &zoir, value.array_literal);
        }
    }

    return manifest;
}

fn strings(arena: Allocator, zoir: *const Zoir, items: Zoir.Node.Index.Range) ManifestError![]const []const u8 {
    const found = try arena.alloc([]const u8, items.len);
    for (found, 0..) |*text, index| {
        const value = items.at(@intCast(index)).get(zoir);
        if (value != .string_literal) return error.InvalidManifest;
        text.* = try arena.dupe(u8, value.string_literal);
    }

    return found;
}

/// The directories and `.zig` and `.zon` files that `fmt-check` and `lint` check:
/// the entries of `paths`. When there are no paths, or they include the whole
/// directory, the entries at the top of the directory.
pub fn sourceEntries(
    /// Memory for the result.
    arena: Allocator,
    /// The system interface.
    io: Io,
    /// The `.paths` of the manifest.
    paths: []const []const u8,
) ![]const []const u8 {
    var found: std.ArrayList([]const u8) = .empty;
    if (paths.len == 0 or includesAll(paths)) {
        try addTopEntries(arena, io, &found);

        return found.items;
    }
    for (paths) |path| {
        if (!isZigFile(path)) {
            const stat = Io.Dir.cwd().statFile(io, path, .{}) catch |err| {
                if (err == error.FileNotFound) continue;

                return err;
            };
            if (stat.kind != .directory) continue;
        }
        try found.append(arena, path);
    }

    return found.items;
}

fn addTopEntries(arena: Allocator, io: Io, found: *std.ArrayList([]const u8)) !void {
    var directory = try Io.Dir.cwd().openDir(io, ".", .{ .iterate = true });
    defer directory.close(io);
    var entries = directory.iterate();

    while (try entries.next(io)) |entry| {
        if (std.mem.startsWith(u8, entry.name, ".") or isSkipped(entry.name)) continue;
        const wanted = entry.kind == .directory or (entry.kind == .file and isZigFile(entry.name));
        if (wanted) try found.append(arena, try arena.dupe(u8, entry.name));
    }
    std.mem.sort([]const u8, found.items, {}, isPathBefore);
}

fn includesAll(paths: []const []const u8) bool {
    for (paths) |path| {
        if (path.len == 0 or std.mem.eql(u8, path, ".")) return true;
    }

    return false;
}

fn isZigFile(path: []const u8) bool {
    return std.mem.endsWith(u8, path, ".zig") or std.mem.endsWith(u8, path, ".zon");
}

/// True for a directory that the tools do not check.
pub fn isSkipped(directory_name: []const u8) bool {
    for (skipped_directories) |name| {
        if (std.mem.eql(u8, directory_name, name)) return true;
    }

    return false;
}

fn isPathBefore(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}

/// The usual root file of a package: `src/root.zig`, `src/<name>.zig` or
/// `src/main.zig`. Null when none is there.
pub fn defaultRoot(arena: Allocator, io: Io, manifest: Manifest) Allocator.Error!?[]const u8 {
    const named = if (manifest.name) |name| try std.fmt.allocPrint(arena, "src/{s}.zig", .{name}) else null;

    for ([_]?[]const u8{ "src/root.zig", named, "src/main.zig" }) |candidate| {
        const path = candidate orelse continue;
        // A file that the tool cannot reach is not the root.
        Io.Dir.cwd().access(io, path, .{}) catch continue;

        return path;
    }

    return null;
}

test {
    _ = @import("tests/project_test.zig");
}
