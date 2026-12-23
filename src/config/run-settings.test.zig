//
// Tests run-settings.zig: checks the order the command line, the environment and smoke.toml are
// read in, the lanes raised for `--repeat`, the bad-value sentences and the timeout lookup.
//

const std = @import("std");
const run_settings = @import("run-settings.zig");
const suite_config = @import("suite-config.zig");
const options_module = @import("options.zig");

const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;
const Environ = std.process.Environ;

//
// Resolves settings that must be valid.
//
fn resolve_valid(
    arena: *std.heap.ArenaAllocator,
    options: options_module.Options,
    environment: *const Environ.Map,
    config: *const suite_config.SuiteConfig,
) !run_settings.RunSettings {
    const result = try run_settings.resolve_run_settings(
        arena.allocator(),
        &options,
        environment,
        config,
    );
    try expect(result == .settings);
    return result.settings;
}

//
// smoke.toml's values apply when the command line and environment give none.
//
test "smoke.toml applies when nothing else is given" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var environment = Environ.Map.init(std.testing.allocator);
    defer environment.deinit();

    const config: suite_config.SuiteConfig = .{
        .lanes = 7,
        .output_lines = 9,
    };
    const settings = try resolve_valid(&arena, .{}, &environment, &config);
    try expectEqual(@as(u32, 7), settings.lanes);
    try expectEqual(@as(?u32, null), settings.timeout_override_seconds);
    try expectEqual(.lanes, settings.output_mode);
    try expectEqual(@as(u32, 9), settings.output_lines);
}

//
// A one-lane run shows the full view unless told otherwise, and the command line's output mode
// and line count beat smoke.toml's.
//
test "the output mode and line count" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var environment = Environ.Map.init(std.testing.allocator);
    defer environment.deinit();

    var settings = try resolve_valid(&arena, .{ .lanes = 1 }, &environment, &.{});
    try expectEqual(.full, settings.output_mode);
    try expectEqual(suite_config.output_lines_default, settings.output_lines);

    settings = try resolve_valid(&arena, .{ .lanes = 1 }, &environment, &.{ .output = .lanes });
    try expectEqual(.lanes, settings.output_mode);

    settings = try resolve_valid(&arena, .{
        .output_mode = .full,
        .output_lines = 3,
    }, &environment, &.{
        .output = .lanes,
        .output_lines = 20,
    });
    try expectEqual(.full, settings.output_mode);
    try expectEqual(@as(u32, 3), settings.output_lines);
}

//
// The environment beats smoke.toml.
//
test "the environment beats smoke.toml" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var environment = Environ.Map.init(std.testing.allocator);
    defer environment.deinit();
    try environment.put("SMK_LANES", "2");
    try environment.put("SMK_TIMEOUT_SECONDS", "40");

    const settings = try resolve_valid(&arena, .{}, &environment, &.{});
    try expectEqual(@as(u32, 2), settings.lanes);
    try expectEqual(@as(?u32, 40), settings.timeout_override_seconds);
}

//
// The command line beats the environment, so a bad environment value is never read.
//
test "the command line beats the environment" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var environment = Environ.Map.init(std.testing.allocator);
    defer environment.deinit();
    try environment.put("SMK_LANES", "bad");
    try environment.put("SMK_TIMEOUT_SECONDS", "bad");

    const settings = try resolve_valid(&arena, .{
        .lanes = 1,
        .timeout_seconds = 9,
    }, &environment, &.{});
    try expectEqual(@as(u32, 1), settings.lanes);
    try expectEqual(9, settings.timeout_override_seconds);
}

//
// Lanes rise to the repeat count so copies of a test start together.
//
test "lanes rise to the repeat count" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var environment = Environ.Map.init(std.testing.allocator);
    defer environment.deinit();

    const settings = try resolve_valid(&arena, .{
        .lanes = 1,
        .repeat = 3,
    }, &environment, &.{});
    try expectEqual(3, settings.lanes);
}

//
// A bad environment value is a problem naming the variable and its value.
//
test "bad environment values are problems" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var environment = Environ.Map.init(std.testing.allocator);
    defer environment.deinit();

    try environment.put("SMK_LANES", "0");
    const lanes_result = try run_settings.resolve_run_settings(
        arena.allocator(),
        &.{},
        &environment,
        &.{},
    );
    try expect(lanes_result == .problem);
    try expectEqualStrings(
        "SMK_LANES is \"0\"; it must be a whole number from 1 to 256.",
        lanes_result.problem,
    );

    _ = environment.swapRemove("SMK_LANES");
    try environment.put("SMK_TIMEOUT_SECONDS", "forever");
    const timeout_result = try run_settings.resolve_run_settings(
        arena.allocator(),
        &.{},
        &environment,
        &.{},
    );
    try expect(timeout_result == .problem);
    try expectEqualStrings(
        "SMK_TIMEOUT_SECONDS is \"forever\"; it must be a whole number from 1 to 86400.",
        timeout_result.problem,
    );
}

//
// The run's override replaces every test timeout; without it smoke.toml's apply.
//
test "timeout_seconds_for_test prefers the override" {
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
    const with_override: run_settings.RunSettings = .{
        .lanes = 1,
        .timeout_override_seconds = 5,
        .output_mode = .lanes,
        .output_lines = 5,
    };
    const without_override: run_settings.RunSettings = .{
        .lanes = 1,
        .timeout_override_seconds = null,
        .output_mode = .lanes,
        .output_lines = 5,
    };
    try expectEqual(@as(u32, 5), run_settings.timeout_seconds_for_test(
        &with_override,
        &config,
        "deploy",
    ));
    try expectEqual(@as(u32, 900), run_settings.timeout_seconds_for_test(
        &without_override,
        &config,
        "deploy",
    ));
    try expectEqual(@as(u32, 30), run_settings.timeout_seconds_for_test(
        &without_override,
        &config,
        "version",
    ));
}
