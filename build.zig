const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const core = b.createModule(.{
        .root_source_file = b.path("src/core/root.zig"),
    });
    const adapters = b.createModule(.{
        .root_source_file = b.path("src/adapters/root.zig"),
        .imports = &.{.{ .name = "core", .module = core }},
    });
    const use_cases = b.createModule(.{
        .root_source_file = b.path("src/use_cases/run.zig"),
        .imports = &.{
            .{ .name = "core", .module = core },
            .{ .name = "adapters", .module = adapters },
        },
    });
    const wiki = b.addModule("zig_wiki", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "core", .module = core },
            .{ .name = "adapters", .module = adapters },
            .{ .name = "use_cases", .module = use_cases },
        },
    });
    const exe = b.addExecutable(.{ .name = "zig-wiki", .root_module = b.createModule(.{
        .root_source_file = b.path("src/cli/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "use_cases", .module = use_cases }},
    }) });
    b.installArtifact(exe);
    const run = b.addRunArtifact(exe);
    run.step.dependOn(b.getInstallStep());
    run.addPassthruArgs();
    b.step("run", "Run zig-wiki").dependOn(&run.step);

    const tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("tests/wiki_test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "zig_wiki", .module = wiki },
            .{ .name = "use_cases", .module = use_cases },
        },
    }) });
    b.step("test", "Run wiki tests").dependOn(&b.addRunArtifact(tests).step);
}
