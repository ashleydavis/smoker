//
// Tests suite-config.zig: parses full, empty and broken smoke.zon files, checks every range and
// name rule, the per-test timeout lookup and behaviour when allocation fails.
//

const std = @import("std");
const suite_config = @import("suite-config.zig");

const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;
const Allocator = std.mem.Allocator;

//
// Parses smoke.zon text that must be valid and returns the config.
//
fn parse_valid(
    arena: *std.heap.ArenaAllocator,
    source: [:0]const u8,
) !suite_config.SuiteConfig {
    const result = try suite_config.parse_suite_config(arena.allocator(), source);
    if (result == .problem) {
        std.debug.print("unexpected problem: {s}\n", .{result.problem});
    }
    try expect(result == .config);
    return result.config;
}

//
// Parses smoke.zon text that must be refused and checks the problem starts with `expected`.
//
fn expect_problem(source: [:0]const u8, expected: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const result = try suite_config.parse_suite_config(arena.allocator(), source);
    try expect(result == .problem);
    if (!std.mem.startsWith(u8, result.problem, expected)) {
        std.debug.print("problem was: {s}\n", .{result.problem});
        return error.TestExpectedEqual;
    }
}

//
// An empty struct gives every default.
//
test "an empty file gives the defaults" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const config = try parse_valid(&arena, ".{}");
    try expectEqual(suite_config.lanes_default, config.lanes);
    try expectEqual(suite_config.timeout_seconds_default, config.timeout_seconds);
    try expectEqual(suite_config.setup_timeout_seconds_default, config.setup_timeout_seconds);
    try expectEqual(@as(usize, 0), config.test_timeouts.len);
    try expectEqual(@as(usize, 0), config.env.len);
    try expectEqual(@as(usize, 0), config.env_removed.len);
}

//
// Every field is read.
//
test "every field is read" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const config = try parse_valid(&arena,
        \\.{
        \\    .lanes = 3,
        \\    .timeout_seconds = 60,
        \\    .setup_timeout_seconds = 120,
        \\    .output = .full,
        \\    .output_lines = 12,
        \\    .test_timeouts = .{
        \\        .{ .name = "deploy", .seconds = 900 },
        \\    },
        \\    .env = .{
        \\        .{ .name = "NODE_ENV", .value = "testing" },
        \\    },
        \\    .env_removed = .{ "ACARG_CONFIG", "SMK_LANES" },
        \\}
    );
    try expectEqual(@as(u32, 3), config.lanes);
    try expectEqual(@as(u32, 60), config.timeout_seconds);
    try expectEqual(@as(u32, 120), config.setup_timeout_seconds);
    try expectEqual(@as(?@import("options.zig").OutputMode, .full), config.output);
    try expectEqual(@as(u32, 12), config.output_lines);
    try expectEqualStrings("deploy", config.test_timeouts[0].name);
    try expectEqual(@as(u32, 900), config.test_timeouts[0].seconds);
    try expectEqualStrings("NODE_ENV", config.env[0].name);
    try expectEqualStrings("testing", config.env[0].value);
    try expectEqualStrings("ACARG_CONFIG", config.env_removed[0]);
    try expectEqualStrings("SMK_LANES", config.env_removed[1]);
}

//
// Text that is not ZON, and a field smk does not know, are refused with the parser's reason.
//
test "a file the parser refuses is reported" {
    try expect_problem(".{ .lanes = }", "smoke.zon is not valid: ");
    try expect_problem(".{ .colour = 1 }", "smoke.zon is not valid: ");
    try expect_problem(".{ .lanes = \"five\" }", "smoke.zon is not valid: ");
}

//
// Every count outside its range is refused with the field's name.
//
test "counts out of range are refused" {
    try expect_problem(".{ .lanes = 0 }", "smoke.zon sets lanes to 0; it must be from 1 to 256.");
    try expect_problem(".{ .lanes = 300 }", "smoke.zon sets lanes to 300");
    try expect_problem(".{ .timeout_seconds = 0 }", "smoke.zon sets timeout_seconds to 0");
    try expect_problem(
        ".{ .setup_timeout_seconds = 90000 }",
        "smoke.zon sets setup_timeout_seconds to 90000",
    );
    try expect_problem(".{ .output_lines = 0 }", "smoke.zon sets output_lines to 0");
    try expect_problem(
        ".{ .output_lines = 101 }",
        "smoke.zon sets output_lines to 101; it must be from 1 to 100.",
    );
    try expect_problem(
        ".{ .test_timeouts = .{ .{ .name = \"a\", .seconds = 0 } } }",
        "smoke.zon gives the test a a timeout of 0; it must be from 1 to 86400.",
    );
    try expect_problem(
        ".{ .test_timeouts = .{ .{ .name = \"a\", .seconds = 86401 } } }",
        "smoke.zon gives the test a a timeout of 86401",
    );
    try expect_problem(
        ".{ .test_timeouts = .{ .{ .name = \"\", .seconds = 5 } } }",
        "smoke.zon has a test_timeouts entry with an empty name.",
    );
}

//
// Variable names must be shell names, and smoke.zon may not set the variables smk sets.
//
test "bad variable names are refused" {
    try expect_problem(
        ".{ .env = .{ .{ .name = \"1ABC\", .value = \"x\" } } }",
        "smoke.zon has \"1ABC\" in env, which is not a variable name.",
    );
    try expect_problem(
        ".{ .env = .{ .{ .name = \"SMK_LANES\", .value = \"2\" } } }",
        "smoke.zon sets SMK_LANES in env, which smk sets for every test itself.",
    );
    try expect_problem(
        ".{ .env = .{ .{ .name = \"TMPDIR\", .value = \"/x\" } } }",
        "smoke.zon sets TMPDIR in env",
    );
    try expect_problem(
        ".{ .env = .{ .{ .name = \"PWD\", .value = \"/x\" } } }",
        "smoke.zon sets PWD in env",
    );
    try expect_problem(
        ".{ .env_removed = .{ \"A-B\" } }",
        "smoke.zon has \"A-B\" in env_removed, which is not a variable name.",
    );
}

//
// is_variable_name accepts letters, digits and underscores not starting with a digit.
//
test "is_variable_name" {
    try expect(suite_config.is_variable_name("PATH"));
    try expect(suite_config.is_variable_name("_x1"));
    try expect(!suite_config.is_variable_name(""));
    try expect(!suite_config.is_variable_name("9X"));
    try expect(!suite_config.is_variable_name("A B"));
}

//
// A test named in test_timeouts gets its own timeout and every other test gets the suite's.
//
test "test_timeout_seconds prefers the test's own entry" {
    const timeouts = [_]suite_config.TestTimeout{
        .{
            .name = "deploy",
            .seconds = 900,
        },
    };
    const config: suite_config.SuiteConfig = .{
        .timeout_seconds = 30,
        .test_timeouts = &timeouts,
    };
    try expectEqual(@as(u32, 900), suite_config.test_timeout_seconds(&config, "deploy"));
    try expectEqual(@as(u32, 30), suite_config.test_timeout_seconds(&config, "version"));
}

//
// A test_timeouts entry for a test the suite does not have is found.
//
test "find_unknown_timeout_name finds a timeout for a missing test" {
    const timeouts = [_]suite_config.TestTimeout{
        .{
            .name = "version",
            .seconds = 9,
        },
        .{
            .name = "gone",
            .seconds = 9,
        },
    };
    const config: suite_config.SuiteConfig = .{
        .test_timeouts = &timeouts,
    };
    const unknown = suite_config.find_unknown_timeout_name(&config, &.{ "version", "deploy" });
    try expectEqualStrings("gone", unknown.?);

    const known = suite_config.find_unknown_timeout_name(&config, &.{ "version", "gone" });
    try expectEqual(@as(?[]const u8, null), known);
}

//
// Parses one smoke.zon text for checkAllAllocationFailures.
//
fn parse_with_allocator(allocator: Allocator, source: [:0]const u8) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();

    _ = try suite_config.parse_suite_config(arena.allocator(), source);
}

//
// Every allocation on the valid path and on each problem path can fail without a leak or crash.
//
test "parse_suite_config survives every allocation failure" {
    const sources = [_][:0]const u8{
        ".{ .env = .{ .{ .name = \"A\", .value = \"b\" } }, .env_removed = .{ \"C\" } }",
        ".{ .lanes = }",
        ".{ .lanes = 0 }",
        ".{ .test_timeouts = .{ .{ .name = \"\", .seconds = 5 } } }",
        ".{ .test_timeouts = .{ .{ .name = \"a\", .seconds = 0 } } }",
        ".{ .env = .{ .{ .name = \"1\", .value = \"x\" } } }",
        ".{ .env = .{ .{ .name = \"SMK_A\", .value = \"x\" } } }",
        ".{ .env_removed = .{ \"A-B\" } }",
    };
    for (sources) |source| {
        try std.testing.checkAllAllocationFailures(
            std.testing.allocator,
            parse_with_allocator,
            .{source},
        );
    }
}
