const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const wiki = b.addModule("zig_wiki", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const exe = b.addExecutable(.{ .name = "zig-wiki", .root_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"), .target = target, .optimize = optimize,
        .imports = &.{.{ .name = "zig_wiki", .module = wiki }},
    }) });
    b.installArtifact(exe);
    const run = b.addRunArtifact(exe);
    run.step.dependOn(b.getInstallStep());
    run.addPassthruArgs();
    b.step("run", "Run zig-wiki").dependOn(&run.step);

    const tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("tests/wiki_test.zig"), .target = target, .optimize = optimize,
        .imports = &.{.{ .name = "zig_wiki", .module = wiki }},
    }) });
    b.step("test", "Run wiki tests").dependOn(&b.addRunArtifact(tests).step);
}
