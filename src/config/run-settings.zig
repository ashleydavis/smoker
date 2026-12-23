//
// Works out a run's lane count and timeouts from the command line, the environment and smoke.toml,
// in that order, so the same setting means the same thing wherever it is given.
//

const std = @import("std");
const options_module = @import("options.zig");
const suite_config = @import("suite-config.zig");

const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Options = options_module.Options;
const SuiteConfig = suite_config.SuiteConfig;

//
// The environment variable that sets the lane count when `--lanes` is not given.
//
pub const lanes_variable = "SMK_LANES";

//
// The environment variable that sets every test's timeout when `--timeout` is not given.
//
pub const timeout_variable = "SMK_TIMEOUT_SECONDS";

//
// The settings a run uses, after the command line, the environment and smoke.toml are combined.
//
pub const RunSettings = struct {
    //
    // How many tests run at once. Never fewer than `repeat`, so the copies of a test start
    // together, which is what lets `--repeat` find collisions.
    //
    lanes: u32,
    //
    // A timeout in seconds that replaces every test timeout in smoke.toml, from `--timeout` or
    // SMK_TIMEOUT_SECONDS. Null keeps smoke.toml's timeouts.
    //
    timeout_override_seconds: ?u32,
    //
    // How the output of running tests is shown: `--output`, then smoke.toml, then the full view
    // for a one-lane run, whose single test has the whole terminal, and the lanes view otherwise.
    //
    output_mode: options_module.OutputMode,
    //
    // How many lines of each running test's output the lanes view shows: `--lines`, then
    // smoke.toml.
    //
    output_lines: u32,
};

//
// What resolve_run_settings found: the settings, or a sentence naming an environment variable with
// a bad value.
//
pub const SettingsResult = union(enum) {
    //
    // The combined settings.
    //
    settings: RunSettings,
    //
    // The first bad value, for the person who ran smk.
    //
    problem: []const u8,
};

//
// Combines `options`, `environment` and `config` into the run's settings. Allocates the problem
// sentence, when there is one, from `arena`.
//
pub fn resolve_run_settings(
    arena: Allocator,
    options: *const Options,
    environment: *const std.process.Environ.Map,
    config: *const SuiteConfig,
) Allocator.Error!SettingsResult {
    assert(options.repeat >= 1);
    assert(config.lanes >= 1);

    var lanes = config.lanes;
    if (options.lanes) |given_lanes| {
        lanes = given_lanes;
    } else {
        if (environment.get(lanes_variable)) |text| {
            lanes = options_module.parse_count(text, options_module.lanes_max) orelse {
                return .{ .problem = try variable_problem(
                    arena,
                    lanes_variable,
                    text,
                    options_module.lanes_max,
                ) };
            };
        }
    }

    var timeout_override_seconds = options.timeout_seconds;
    if (timeout_override_seconds == null) {
        if (environment.get(timeout_variable)) |text| {
            const timeout_max = options_module.timeout_seconds_max;
            timeout_override_seconds = options_module.parse_count(text, timeout_max) orelse {
                return .{ .problem = try variable_problem(
                    arena,
                    timeout_variable,
                    text,
                    timeout_max,
                ) };
            };
        }
    }

    if (lanes < options.repeat) {
        lanes = options.repeat;
    }
    assert(lanes >= 1);
    assert(lanes <= options_module.lanes_max);
    var output_mode: options_module.OutputMode = .lanes;
    if (lanes == 1) {
        output_mode = .full;
    }
    if (options.output_mode orelse config.output) |chosen_mode| {
        output_mode = chosen_mode;
    }
    return .{ .settings = .{
        .lanes = lanes,
        .timeout_override_seconds = timeout_override_seconds,
        .output_mode = output_mode,
        .output_lines = options.output_lines orelse config.output_lines,
    } };
}

//
// Builds the sentence for an environment variable whose value is not a count in range.
//
fn variable_problem(
    arena: Allocator,
    variable_name: []const u8,
    value: []const u8,
    count_max: u32,
) Allocator.Error![]const u8 {
    assert(count_max >= 1);
    return std.fmt.allocPrint(
        arena,
        "{s} is \"{s}\"; it must be a whole number from 1 to {d}.",
        .{ variable_name, value, count_max },
    );
}

//
// Returns the timeout in seconds for the test called `test_name`: the run's override when there
// is one, otherwise what smoke.toml gives that test.
//
pub fn timeout_seconds_for_test(
    settings: *const RunSettings,
    config: *const SuiteConfig,
    test_name: []const u8,
) u32 {
    assert(test_name.len > 0);
    if (settings.timeout_override_seconds) |override_seconds| {
        assert(override_seconds >= 1);
        return override_seconds;
    }
    return suite_config.test_timeout_seconds(config, test_name);
}

test {
    _ = @import("run-settings.test.zig");
}
