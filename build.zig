const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const diagnostics = b.createModule(.{
        .root_source_file = b.path("src/diagnostics.zig"),
        .target = target,
        .optimize = optimize,
    });
    const core = b.createModule(.{
        .root_source_file = b.path("src/core/root.zig"),
    });
    const adapters = b.createModule(.{
        .root_source_file = b.path("src/adapters/root.zig"),
        .imports = &.{.{ .name = "core", .module = core }},
    });
    adapters.addImport("diagnostics", diagnostics);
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
    const options = b.addOptions();
    options.addOption([]const u8, "version", @import("build.zig.zon").version);
    exe.root_module.addOptions("cli_options", options);
    exe.root_module.addImport("diagnostics", diagnostics);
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
    const test_step = b.step("test", "Run wiki tests");
    test_step.dependOn(&b.addRunArtifact(tests).step);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = diagnostics })).step);
}

/// Register a host-side tool; no dependency on the consumer's runtime modules.
pub fn addWikiStep(b: *std.Build, dep: *std.Build.Dependency, options: struct { step_name: []const u8 = "wiki" }) void {
    const run = b.addRunArtifact(dep.artifact("zig-wiki"));
    run.setCwd(b.path("."));
    run.addPassthruArgs();
    b.step(options.step_name, "Manage the project Wiki (-- init|check|impact|report)").dependOn(&run.step);
}
