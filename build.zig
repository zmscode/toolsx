const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    // A tool runs often, so it gets a safe optimized build by default.
    const optimize = b.option(std.builtin.Optimize, "optimize", "The optimization mode") orelse .safe;
    const stdx = b.dependency("stdx", .{ .target = target, .optimize = optimize });
    const imports: []const std.Build.Module.Import = &.{
        .{ .name = "stdx", .module = stdx.module("stdx") },
    };

    const exe = b.addExecutable(.{
        .name = "toolsx",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = imports,
        }),
    });
    b.installArtifact(exe);

    const run = b.addRunArtifact(exe);
    run.addPassthruArgs();
    // It checks the project in the current directory, and prints while it runs.
    run.setCwd(b.path("."));
    run.stdio = .inherit;
    b.step("run", "Run toolsx on this project").dependOn(&run.step);

    const tests = b.addRunArtifact(b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            // `mutate/tests/memory_test.zig` asks the C library for the process id.
            .link_libc = true,
            .imports = imports,
        }),
    }));
    b.step("test", "Run tests").dependOn(&tests.step);

    addCallgraphCheck(b, exe);
}

/// `zig build callgraph-check` compares the graph of a small project with the
/// expected one. It is not part of `test`, as it needs the patched compiler.
fn addCallgraphCheck(b: *std.Build, exe: *std.Build.Step.Compile) void {
    const step = b.step("callgraph-check", "Check the graph of a small project. Needs -Dzig-air");
    const compiler = b.option([]const u8, "zig-air", "The full path of the patched compiler") orelse {
        step.dependOn(&b.addFail("give the patched compiler with -Dzig-air=<path>").step);
        return;
    };
    const check = b.addRunArtifact(exe);
    check.addArgs(&.{ "callgraph", b.fmt("--compiler={s}", .{compiler}), "--format=dot" });
    // The files end with `.in` in the source, so no tool takes them for code of
    // `toolsx`.
    const project = b.addWriteFiles();
    _ = project.addCopyFile(b.path("src/callgraph/check/build.zig.in"), "build.zig");
    _ = project.addCopyFile(b.path("src/callgraph/check/main.zig.in"), "src/main.zig");
    check.setCwd(project.getDirectory());
    // The compiler can change with the same path.
    check.has_side_effects = true;
    check.expectStdOutEqual(@embedFile("src/callgraph/check/expected.dot"));
    step.dependOn(&check.step);
}
