const std = @import("std");

const version = @import("build.zig.zon").version;

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const strip = b.option(bool, "strip", "Strip debug info from the executable");
    const libcurl = b.option(bool, "libcurl", "Send HTTP requests with the libcurl of the system (default: on for macOS and Linux)") orelse
        (target.result.os.tag == .macos or target.result.os.tag == .linux);
    // libcurl is loaded with dlopen, which on Linux needs a dynamically linked glibc executable.
    const link_libc = libcurl and target.result.os.tag == .linux;
    if (link_libc and !target.result.abi.isGnu()) {
        std.debug.panic("libcurl on Linux needs a glibc target such as x86_64-linux-gnu.2.17, not {s}", .{@tagName(target.result.abi)});
    }

    const options = b.addOptions();
    options.addOption([]const u8, "version", version);
    options.addOption(bool, "libcurl", libcurl);

    const exe = b.addExecutable(.{
        .name = "remotebrowser",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .strip = strip,
            .link_libc = if (link_libc) true else null,
            .imports = &.{.{ .name = "build_options", .module = options.createModule() }},
        }),
    });
    b.installArtifact(exe);

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    if (b.args) |args| run_cmd.addArgs(args);
    const run_step = b.step("run", "Run the CLI");
    run_step.dependOn(&run_cmd.step);

    // The tests also run the built executable, so they get its path.
    const test_options = b.addOptions();
    test_options.addOption([]const u8, "version", version);
    test_options.addOption(bool, "libcurl", libcurl);
    test_options.addOptionPath("exe_path", exe.getEmittedBin());

    const tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/tests.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = if (link_libc) true else null,
            .imports = &.{.{ .name = "build_options", .module = test_options.createModule() }},
        }),
    });
    const run_tests = b.addRunArtifact(tests);
    const test_step = b.step("test", "Run the tests");
    test_step.dependOn(&run_tests.step);
}
