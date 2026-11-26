const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const ui = b.addModule("chezui", .{ .root_source_file = b.path("src/root.zig"), .target = target, .optimize = optimize });
    const headers = b.addTranslateC(.{ .root_source_file = b.path("src/explorer/sdl.h"), .target = target, .optimize = optimize });
    if (b.option([]const u8, "sdl-include", "SDL3 include directory")) |dir| headers.addIncludePath(.{ .cwd_relative = dir });
    const app = b.createModule(.{ .root_source_file = b.path("src/explorer/main.zig"), .target = target, .optimize = optimize });
    if (b.option([]const u8, "ttf-prefix", "SDL3_ttf installation prefix")) |dir| {
        headers.addIncludePath(.{ .cwd_relative = b.pathJoin(&.{ dir, "include" }) });
        const libs: std.Build.LazyPath = .{ .cwd_relative = b.pathJoin(&.{ dir, "lib" }) };
        app.addLibraryPath(libs);
        app.addRPath(libs);
    }
    app.linkSystemLibrary("SDL3_ttf", .{});
    app.addImport("chezui", ui);
    app.addImport("sdl", headers.createModule());
    if (b.option([]const u8, "sdl-lib", "SDL3 library directory")) |dir| {
        app.addLibraryPath(.{ .cwd_relative = dir });
        app.addRPath(.{ .cwd_relative = dir });
    }
    app.linkSystemLibrary("SDL3", .{});
    const exe = b.addExecutable(.{ .name = "chezui-explorer", .root_module = app });
    b.installArtifact(exe);
    const run = b.addRunArtifact(exe);
    run.addPassthruArgs();
    b.step("explore", "Open the component explorer").dependOn(&run.step);
    const tests = b.addRunArtifact(b.addTest(.{ .root_module = ui }));
    b.step("test", "Test control interaction").dependOn(&tests.step);
    const interaction_tests = b.addRunArtifact(b.addTest(.{ .root_module = app }));
    b.step("test-explorer", "Test native explorer focus and activation").dependOn(&interaction_tests.step);
}
