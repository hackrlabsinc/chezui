const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const ui = b.addModule("chezui", .{ .root_source_file = b.path("src/root.zig"), .target = target, .optimize = optimize });
    const headers = b.addTranslateC(.{ .root_source_file = b.path("src/backends/sdl/sdl.h"), .target = target, .optimize = optimize });
    const sdl = headers.createModule();
    // Applications import `chezui-sdl` for the canvas and window, and its `c` for the SDL API.
    const backend = b.addModule("chezui-sdl", .{ .root_source_file = b.path("src/backends/sdl/root.zig"), .target = target, .optimize = optimize });
    backend.addImport("chezui", ui);
    backend.addImport("sdl", sdl);
    if (b.option([]const u8, "sdl-include", "SDL3 include directory")) |dir| headers.addIncludePath(.{ .cwd_relative = dir });
    if (b.option([]const u8, "ttf-prefix", "SDL3_ttf installation prefix")) |dir| {
        headers.addIncludePath(.{ .cwd_relative = b.pathJoin(&.{ dir, "include" }) });
        const libs: std.Build.LazyPath = .{ .cwd_relative = b.pathJoin(&.{ dir, "lib" }) };
        backend.addLibraryPath(libs);
        backend.addRPath(libs);
    }
    if (b.option([]const u8, "sdl-lib", "SDL3 library directory")) |dir| {
        backend.addLibraryPath(.{ .cwd_relative = dir });
        backend.addRPath(.{ .cwd_relative = dir });
    }
    backend.linkSystemLibrary("SDL3_ttf", .{});
    backend.linkSystemLibrary("SDL3", .{});
    const app = b.createModule(.{ .root_source_file = b.path("src/explorer/main.zig"), .target = target, .optimize = optimize });
    app.addImport("chezui", ui);
    app.addImport("chezui-sdl", backend);
    // AT-SPI publishes the accessibility tree on Linux. Elsewhere the module has
    // the same interface and reports the tree unavailable.
    const linux = target.result.os.tag == .linux;
    const bridge = if (linux) "src/platform/linux/bridge.zig" else "src/platform/unavailable.zig";
    const linux_access = b.addModule("chezui-atspi", .{ .root_source_file = b.path(bridge), .target = target, .optimize = optimize });
    linux_access.addImport("chezui", ui);
    app.addImport("linux_access", linux_access);
    if (linux) {
        linux_access.addCSourceFile(.{ .file = b.path("src/platform/linux/atspi.c") });
        for ([_][]const u8{ "atk", "atk-bridge-2.0", "gobject-2.0", "glib-2.0" }) |library| linux_access.linkSystemLibrary(library, .{ .use_pkg_config = .force });
    }
    const exe = b.addExecutable(.{ .name = "chezui-explorer", .root_module = app });
    b.installArtifact(exe);
    const run = b.addRunArtifact(exe);
    run.addPassthruArgs();
    b.step("explore", "Open the component explorer").dependOn(&run.step);
    const tests = b.addRunArtifact(b.addTest(.{ .root_module = ui }));
    b.step("test", "Test control interaction").dependOn(&tests.step);
    const interaction_tests = b.addRunArtifact(b.addTest(.{ .root_module = app }));
    b.step("test-explorer", "Test native explorer focus and activation").dependOn(&interaction_tests.step);
    const unavailable = b.createModule(.{ .root_source_file = b.path("src/platform/unavailable.zig"), .target = target, .optimize = optimize });
    unavailable.addImport("chezui", ui);
    tests.step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = unavailable })).step);
    // The SDL backend's tests need SDL3, like the explorer's.
    interaction_tests.step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = backend })).step);
}
