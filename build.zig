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
}
