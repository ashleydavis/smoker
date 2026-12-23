//
// Builds smk and its unit tests.
//
//   zig build                  builds smk into zig-out/bin/smk
//   zig build test             runs every unit test
//   zig build compile          compiles smk and its unit tests for Linux, macOS and Windows
//   zig build -Dcoverage=true  builds smk and zig-out/bin/unit-tests with the LLVM backend, whose
//                              debug information kcov reads, for scripts/coverage.sh
//   zig build -Dversion=1.2.3  stamps the version `smk --version` prints, for the release workflow
//

const std = @import("std");

//
// The platforms `zig build compile` compiles for besides this machine: one per other operating
// system smk runs on, since most of smk's platform code differs by operating system, not by CPU.
//
const other_compile_targets = [_]std.Target.Query{
    .{ .cpu_arch = .x86_64, .os_tag = .linux },
    .{ .cpu_arch = .aarch64, .os_tag = .macos },
    .{ .cpu_arch = .x86_64, .os_tag = .windows },
};

//
// Defines the build steps listed at the top of this file.
//
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    //
    // Zig's own backend writes debug information kcov cannot map to source lines, so a coverage
    // build uses LLVM. Every other build uses the default, which compiles faster.
    //
    const is_coverage = b.option(bool, "coverage", "Build for kcov coverage.") orelse false;
    const version = b.option([]const u8, "version", "The version smk reports.") orelse
        "0.0.0-dev";

    const build_options = b.addOptions();
    build_options.addOption([]const u8, "version", version);

    const smk_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        //
        // smk reaps and signals process groups with waitpid and kill, which come from the C
        // library on every platform smk runs on.
        //
        .link_libc = true,
    });
    smk_module.addOptions("build_options", build_options);
    smk_module.addImport("toml", toml_module(b, target, optimize));

    var use_llvm: ?bool = null;
    if (is_coverage) {
        use_llvm = true;
    }

    const smk = b.addExecutable(.{
        .name = "smk",
        .root_module = smk_module,
        .use_llvm = use_llvm,
    });
    b.installArtifact(smk);

    const unit_tests = b.addTest(.{
        .root_module = smk_module,
        .use_llvm = use_llvm,
    });
    const test_step = b.step("test", "Run the unit tests.");
    test_step.dependOn(&b.addRunArtifact(unit_tests).step);

    //
    // Compiles smk and its unit tests, without running or installing anything, for this machine
    // and for Linux, macOS and Windows, so a change that breaks another platform's build fails
    // before it is committed rather than in CI. The pre-commit hook runs it through
    // scripts/check.sh.
    //
    const compile_step = b.step("compile", "Compile smk and its unit tests for every platform.");
    compile_step.dependOn(&smk.step);
    compile_step.dependOn(&unit_tests.step);
    for (other_compile_targets) |query| {
        const other_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = b.resolveTargetQuery(query),
            .optimize = optimize,
            .link_libc = true,
        });
        other_module.addOptions("build_options", build_options);
        other_module.addImport("toml", toml_module(b, b.resolveTargetQuery(query), optimize));
        const other_smk = b.addExecutable(.{ .name = "smk", .root_module = other_module });
        const other_tests = b.addTest(.{ .root_module = other_module });
        compile_step.dependOn(&other_smk.step);
        compile_step.dependOn(&other_tests.step);
    }

    if (is_coverage) {
        const install_unit_tests = b.addInstallArtifact(unit_tests, .{
            .dest_sub_path = "unit-tests",
        });
        b.getInstallStep().dependOn(&install_unit_tests.step);
    }
}

//
// Returns the zig-toml package's module, which reads smoke.toml and each test's test.toml, built
// for `target`.
//
fn toml_module(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) *std.Build.Module {
    const toml_package = b.dependency("toml", .{ .target = target, .optimize = optimize });
    return toml_package.module("toml");
}
