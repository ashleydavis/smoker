//
// Tests test-environment.zig: checks the variables removed, added and set for scripts and tests,
// and behaviour when allocation fails.
//

const std = @import("std");
const test_environment = @import("test-environment.zig");
const suite_config = @import("../config/suite-config.zig");

const expect = std.testing.expect;
const expectEqualStrings = std.testing.expectEqualStrings;
const Allocator = std.mem.Allocator;
const Environ = std.process.Environ;

//
// The suite every test below runs in.
//
const suite: test_environment.SuiteVariables = .{
    .suite_dir = "/project/smoke-tests",
    .run_dir = "/tmp/smk-run/setup",
    .run_id = "20261207-101500-a1b2",
};

//
// A config that removes one variable and adds another.
//
const config: suite_config.SuiteConfig = .{
    .env = &.{
        .{
            .name = "NODE_ENV",
            .value = "testing",
        },
    },
    .env_removed = &.{"ACARG_CONFIG"},
};

//
// Builds the environment smk itself might have.
//
fn make_base(allocator: Allocator) !Environ.Map {
    var base = Environ.Map.init(allocator);
    errdefer base.deinit();
    try base.put("PATH", "/usr/bin");
    try base.put("ACARG_CONFIG", "/home/me/config");
    try base.put("NODE_ENV", "development");
    return base;
}

//
// A script environment keeps the base, removes `env_removed`, adds `env` over the base and sets
// the suite variables.
//
test "build_script_environment" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var base = try make_base(std.testing.allocator);
    defer base.deinit();

    const environment = try test_environment.build_script_environment(
        arena.allocator(),
        &base,
        &config,
        &suite,
    );
    try expectEqualStrings("/usr/bin", environment.get("PATH").?);
    try expect(environment.get("ACARG_CONFIG") == null);
    try expectEqualStrings("testing", environment.get("NODE_ENV").?);
    try expectEqualStrings("/project/smoke-tests", environment.get("SMK_SUITE_DIR").?);
    try expectEqualStrings("/tmp/smk-run/setup", environment.get("SMK_RUN_DIR").?);
    try expectEqualStrings("20261207-101500-a1b2", environment.get("SMK_RUN_ID").?);
    try expect(environment.get("SMK_TEST_DIR") == null);
    try expectEqualStrings("/project/smoke-tests", environment.get("PWD").?);
}

//
// A test environment adds the test's own variables, puts TMPDIR in the test directory and makes
// SMK_RUN_ID unique to the copy.
//
test "build_test_environment" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var base = try make_base(std.testing.allocator);
    defer base.deinit();

    const test_variables: test_environment.TestVariables = .{
        .test_name = "version",
        .test_dir = "/tmp/smk-run/tests/version-copy-2",
        .test_source_dir = "/project/smoke-tests/version",
        .lane = 3,
        .copy = 2,
    };
    const environment = try test_environment.build_test_environment(
        arena.allocator(),
        &base,
        &config,
        &suite,
        &test_variables,
    );
    try expectEqualStrings("20261207-101500-a1b2-2", environment.get("SMK_RUN_ID").?);
    try expectEqualStrings("version", environment.get("SMK_TEST_NAME").?);
    try expectEqualStrings(
        "/tmp/smk-run/tests/version-copy-2",
        environment.get("SMK_TEST_DIR").?,
    );
    try expectEqualStrings(
        "/project/smoke-tests/version",
        environment.get("SMK_TEST_SOURCE_DIR").?,
    );
    try expectEqualStrings("3", environment.get("SMK_LANE").?);
    try expectEqualStrings(
        "/tmp/smk-run/tests/version-copy-2" ++ std.fs.path.sep_str ++ "tmp",
        environment.get("TMPDIR").?,
    );
    try expectEqualStrings("testing", environment.get("NODE_ENV").?);
    try expectEqualStrings("/tmp/smk-run/tests/version-copy-2", environment.get("PWD").?);
}

//
// Builds a test environment for checkAllAllocationFailures.
//
fn build_with_allocator(allocator: Allocator) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var base = try make_base(arena.allocator());

    const test_variables: test_environment.TestVariables = .{
        .test_name = "version",
        .test_dir = "/t",
        .test_source_dir = "/s",
        .lane = 1,
        .copy = 1,
    };
    _ = try test_environment.build_test_environment(
        arena.allocator(),
        &base,
        &config,
        &suite,
        &test_variables,
    );
}

//
// Every allocation can fail without a leak or a crash.
//
test "build_test_environment survives every allocation failure" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, build_with_allocator, .{});
}
