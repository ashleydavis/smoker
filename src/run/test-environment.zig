//
// Builds the environment each script runs with: smk's own environment, less smoke.toml's
// `env_removed`, plus smoke.toml's `env` and the SMK_ variables that tell a script where it is.
//

const std = @import("std");
const suite_config = @import("../config/suite-config.zig");

const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Environ = std.process.Environ;

//
// What setup.sh, teardown.sh and every test share.
//
pub const SuiteVariables = struct {
    //
    // The suite directory, so scripts can source `$SMK_SUITE_DIR/lib/...`.
    //
    suite_dir: []const u8,
    //
    // The directory setup.sh builds into and the tests read from.
    //
    run_dir: []const u8,
    //
    // The run's id, unique to this run of smk.
    //
    run_id: []const u8,
};

//
// What belongs to one copy of one test.
//
pub const TestVariables = struct {
    //
    // The test's directory name.
    //
    test_name: []const u8,
    //
    // The empty directory that belongs to this copy alone.
    //
    test_dir: []const u8,
    //
    // The test's directory in the suite, where its fixtures are.
    //
    test_source_dir: []const u8,
    //
    // The lane the copy runs in.
    //
    lane: u32,
    //
    // Which copy this is, from 1.
    //
    copy: u32,
};

//
// Builds the environment for setup.sh and teardown.sh. Allocates from `arena`, which owns the
// result.
//
pub fn build_script_environment(
    arena: Allocator,
    base: *const Environ.Map,
    config: *const suite_config.SuiteConfig,
    suite: *const SuiteVariables,
) Allocator.Error!Environ.Map {
    assert(suite.suite_dir.len > 0);
    assert(suite.run_id.len > 0);

    var environment = try base.clone(arena);
    for (config.env_removed) |name| {
        _ = environment.orderedRemove(name);
    }
    for (config.env) |variable| {
        try environment.put(variable.name, variable.value);
    }
    try environment.put("SMK_SUITE_DIR", suite.suite_dir);
    try environment.put("SMK_RUN_DIR", suite.run_dir);
    try environment.put("SMK_RUN_ID", suite.run_id);
    //
    // A script starts in the suite directory. PWD names it the way smk does, so a path reached
    // through a symbolic link, such as macOS's /var, which is /private/var, keeps the form smk
    // gives in the SMK_ variables; without it bash would work out the other form.
    //
    try environment.put("PWD", suite.suite_dir);
    return environment;
}

//
// Builds the environment for one copy of one test: the script environment plus the test's own
// variables, with TMPDIR inside the test directory so `mktemp` stays there, and PWD naming the
// test directory, where it starts.
//
// SMK_RUN_ID gets the copy number after the run id, so two copies of a test started by
// `--repeat` never build the same resource name.
//
pub fn build_test_environment(
    arena: Allocator,
    base: *const Environ.Map,
    config: *const suite_config.SuiteConfig,
    suite: *const SuiteVariables,
    test_variables: *const TestVariables,
) Allocator.Error!Environ.Map {
    assert(test_variables.lane >= 1);
    assert(test_variables.copy >= 1);

    var environment = try build_script_environment(arena, base, config, suite);
    const run_id = try std.fmt.allocPrint(arena, "{s}-{d}", .{
        suite.run_id,
        test_variables.copy,
    });
    const lane = try std.fmt.allocPrint(arena, "{d}", .{test_variables.lane});
    const tmp_dir = try std.fs.path.join(arena, &.{ test_variables.test_dir, "tmp" });
    try environment.put("SMK_RUN_ID", run_id);
    try environment.put("SMK_TEST_NAME", test_variables.test_name);
    try environment.put("SMK_TEST_DIR", test_variables.test_dir);
    try environment.put("SMK_TEST_SOURCE_DIR", test_variables.test_source_dir);
    try environment.put("SMK_LANE", lane);
    try environment.put("TMPDIR", tmp_dir);
    try environment.put("PWD", test_variables.test_dir);
    return environment;
}

test {
    _ = @import("test-environment.test.zig");
}
