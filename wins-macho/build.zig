const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const mod = b.addModule("wins_macho", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    mod.linkSystemLibrary("m", .{});

    const exe = b.addExecutable(.{
        .name = "wins_macho",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "wins_macho", .module = mod },
            },
        }),
    });

    b.installArtifact(exe);

    const corpus_exe = b.addExecutable(.{
        .name = "wins_macho_corpus",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/tools/corpus_fuzzer.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "wins_macho", .module = mod },
            },
        }),
    });
    b.installArtifact(corpus_exe);

    const diff_exe = b.addExecutable(.{
        .name = "wins_macho_diff",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/tools/diff_fuzzer.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "wins_macho", .module = mod },
            },
        }),
    });
    b.installArtifact(diff_exe);

    // Concurrency hunter: fixture-agnostic sweep tool; it never imports the
    // loader in-process, it spawns the real loader binary as a child.
    const hunter_exe = b.addExecutable(.{
        .name = "wins_macho_hunter",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/tools/hunter.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    b.installArtifact(hunter_exe);

    const run_step = b.step("run", "Run wins_macho");
    const run_cmd = b.addRunArtifact(exe);
    run_step.dependOn(&run_cmd.step);
    run_cmd.step.dependOn(b.getInstallStep());
    if (b.args) |args| {
        run_cmd.addArgs(args);
    }

    const mod_tests = b.addTest(.{
        .root_module = mod,
    });
    const run_mod_tests = b.addRunArtifact(mod_tests);

    const exe_tests = b.addTest(.{
        .root_module = exe.root_module,
    });
    const run_exe_tests = b.addRunArtifact(exe_tests);

    const adv_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/adversarial.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "wins_macho", .module = mod },
            },
        }),
    });
    const run_adv_tests = b.addRunArtifact(adv_tests);

    const hunter_tests = b.addTest(.{
        .root_module = hunter_exe.root_module,
    });
    const run_hunter_tests = b.addRunArtifact(hunter_tests);

    const test_step = b.step("test", "Run all unit and adversarial tests");
    test_step.dependOn(&run_mod_tests.step);
    test_step.dependOn(&run_exe_tests.step);
    test_step.dependOn(&run_adv_tests.step);
    test_step.dependOn(&run_hunter_tests.step);
}
