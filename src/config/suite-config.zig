//
// Reads a suite's smoke.zon into a SuiteConfig and checks every value in it, so a mistake in the
// file stops the run with a sentence naming the field before any test starts.
//

const std = @import("std");
const options_module = @import("options.zig");

const assert = std.debug.assert;
const Allocator = std.mem.Allocator;

//
// The lane count when neither the command line, SMK_LANES nor smoke.zon gives one. Five keeps a
// laptop responsive while still cutting a long suite's time to about a fifth.
//
pub const lanes_default: u32 = 5;

//
// The test timeout when neither the command line, SMK_TIMEOUT_SECONDS nor smoke.zon gives one.
// Five minutes is long for a smoke test, so a test that hangs is stopped well before CI gives up.
//
pub const timeout_seconds_default: u32 = 300;

//
// The timeout for setup.sh and teardown.sh when smoke.zon gives none. Setup often builds the app,
// which takes longer than any one test, so it gets fifteen minutes.
//
pub const setup_timeout_seconds_default: u32 = 900;

//
// How many lines of each running test's output the lanes view shows when neither the command line
// nor smoke.zon gives a count. Five lines show what a test is doing without crowding out the other
// lanes.
//
pub const output_lines_default: u32 = 5;

//
// A timeout for one named test, overriding the suite's `timeout_seconds` for that test only.
//
pub const TestTimeout = struct {
    //
    // The test's directory name.
    //
    name: []const u8,
    //
    // The test's timeout in seconds.
    //
    seconds: u32,
};

//
// An environment variable smoke.zon adds to the environment of setup.sh, every test and
// teardown.sh.
//
pub const EnvVariable = struct {
    //
    // The variable's name.
    //
    name: []const u8,
    //
    // The variable's value.
    //
    value: []const u8,
};

//
// The suite's settings, as written in smoke.zon. Every field is optional in the file and takes the
// default below when left out.
//
pub const SuiteConfig = struct {
    //
    // How many tests run at once when the command line and SMK_LANES give no count.
    //
    lanes: u32 = lanes_default,
    //
    // Each test's timeout in seconds, unless `test_timeouts` names the test.
    //
    timeout_seconds: u32 = timeout_seconds_default,
    //
    // The timeout in seconds for setup.sh and for teardown.sh.
    //
    setup_timeout_seconds: u32 = setup_timeout_seconds_default,
    //
    // How the output of running tests is shown when the command line gives no `--output`. Null
    // means the lanes view, or the full view in a one-lane run.
    //
    output: ?options_module.OutputMode = null,
    //
    // How many lines of each running test's output the lanes view shows.
    //
    output_lines: u32 = output_lines_default,
    //
    // Timeouts for tests that need longer or shorter than `timeout_seconds`.
    //
    test_timeouts: []const TestTimeout = &.{},
    //
    // Variables added to the environment, so a test's settings are the same on every machine.
    //
    env: []const EnvVariable = &.{},
    //
    // Variables taken out of the environment, so a developer's shell cannot leak settings into a
    // run.
    //
    env_removed: []const []const u8 = &.{},
};

//
// What parse_suite_config found: the config, or a sentence describing the first problem.
//
pub const ConfigResult = union(enum) {
    //
    // The file was valid.
    //
    config: SuiteConfig,
    //
    // The first problem, as a sentence naming the field.
    //
    problem: []const u8,
};

//
// Parses and checks `source`, the text of smoke.zon. Allocates from `arena`, which owns the
// result.
//
pub fn parse_suite_config(arena: Allocator, source: [:0]const u8) !ConfigResult {
    var diagnostics: std.zon.parse.Diagnostics = .{};
    const config = std.zon.parse.fromSliceAlloc(SuiteConfig, arena, source, &diagnostics, .{
        .ignore_unknown_fields = false,
        .free_on_error = false,
    }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.ParseZon => {
            var text: std.Io.Writer.Allocating = .init(arena);
            try diagnostics.format(&text.writer);
            return .{ .problem = try std.fmt.allocPrint(
                arena,
                "smoke.zon is not valid: {s}",
                .{std.mem.trimEnd(u8, text.written(), "\n")},
            ) };
        },
    };

    if (try check_suite_config(arena, &config)) |problem| {
        return .{ .problem = problem };
    }
    return .{ .config = config };
}

//
// Checks the values smoke.zon set, returning a sentence for the first one out of range, so a typo
// cannot start a run with zero lanes or let the file overwrite a variable smk sets itself.
//
fn check_suite_config(arena: Allocator, config: *const SuiteConfig) Allocator.Error!?[]const u8 {
    if (try count_problem(arena, "lanes", config.lanes, options_module.lanes_max)) |problem| {
        return problem;
    }
    const timeout_seconds_max = options_module.timeout_seconds_max;
    if (try count_problem(
        arena,
        "timeout_seconds",
        config.timeout_seconds,
        timeout_seconds_max,
    )) |problem| {
        return problem;
    }
    if (try count_problem(
        arena,
        "setup_timeout_seconds",
        config.setup_timeout_seconds,
        timeout_seconds_max,
    )) |problem| {
        return problem;
    }
    if (try count_problem(
        arena,
        "output_lines",
        config.output_lines,
        options_module.output_lines_max,
    )) |problem| {
        return problem;
    }
    for (config.test_timeouts) |test_timeout| {
        if (test_timeout.name.len == 0) {
            return try arena.dupe(u8, "smoke.zon has a test_timeouts entry with an empty name.");
        }
        if (test_timeout.seconds < 1 or test_timeout.seconds > timeout_seconds_max) {
            return try std.fmt.allocPrint(
                arena,
                "smoke.zon gives the test {s} a timeout of {d}; it must be from 1 to {d}.",
                .{ test_timeout.name, test_timeout.seconds, timeout_seconds_max },
            );
        }
    }
    for (config.env) |variable| {
        if (try variable_name_problem(arena, "env", variable.name)) |problem| {
            return problem;
        }
    }
    for (config.env_removed) |name| {
        if (!is_variable_name(name)) {
            return try std.fmt.allocPrint(
                arena,
                "smoke.zon has \"{s}\" in env_removed, which is not a variable name.",
                .{name},
            );
        }
    }
    return null;
}

//
// Builds the sentence for a count field outside 1 to `count_max`, or returns null when in range.
//
fn count_problem(
    arena: Allocator,
    field_name: []const u8,
    count: u32,
    count_max: u32,
) Allocator.Error!?[]const u8 {
    assert(count_max >= 1);
    if (count >= 1 and count <= count_max) {
        return null;
    }
    return try std.fmt.allocPrint(
        arena,
        "smoke.zon sets {s} to {d}; it must be from 1 to {d}.",
        .{ field_name, count, count_max },
    );
}

//
// Builds the sentence for a variable smoke.zon may not set: one that is not a variable name, or
// one smk sets for every test itself.
//
fn variable_name_problem(
    arena: Allocator,
    field_name: []const u8,
    name: []const u8,
) Allocator.Error!?[]const u8 {
    if (!is_variable_name(name)) {
        return try std.fmt.allocPrint(
            arena,
            "smoke.zon has \"{s}\" in {s}, which is not a variable name.",
            .{ name, field_name },
        );
    }
    const is_set_by_smk = std.mem.startsWith(u8, name, "SMK_") or
        std.mem.eql(u8, name, "TMPDIR") or
        std.mem.eql(u8, name, "PWD");
    if (is_set_by_smk) {
        return try std.fmt.allocPrint(
            arena,
            "smoke.zon sets {s} in {s}, which smk sets for every test itself.",
            .{ name, field_name },
        );
    }
    return null;
}

//
// Reports whether `name` is a shell variable name: letters, digits and underscores, not starting
// with a digit.
//
pub fn is_variable_name(name: []const u8) bool {
    if (name.len == 0) {
        return false;
    }
    if (std.ascii.isDigit(name[0])) {
        return false;
    }
    for (name) |name_char| {
        if (!std.ascii.isAlphanumeric(name_char) and name_char != '_') {
            return false;
        }
    }
    return true;
}

//
// Returns the timeout in seconds for the test called `test_name`: its `test_timeouts` entry when
// it has one, or the suite's `timeout_seconds`.
//
pub fn test_timeout_seconds(config: *const SuiteConfig, test_name: []const u8) u32 {
    assert(test_name.len > 0);
    for (config.test_timeouts) |test_timeout| {
        if (std.mem.eql(u8, test_timeout.name, test_name)) {
            return test_timeout.seconds;
        }
    }
    assert(config.timeout_seconds >= 1);
    return config.timeout_seconds;
}

//
// Returns the first `test_timeouts` name that is not one of `test_names`, so main.zig can report a
// timeout set for a test that was renamed or removed.
//
pub fn find_unknown_timeout_name(
    config: *const SuiteConfig,
    test_names: []const []const u8,
) ?[]const u8 {
    for (config.test_timeouts) |test_timeout| {
        var is_known = false;
        for (test_names) |test_name| {
            if (std.mem.eql(u8, test_name, test_timeout.name)) {
                is_known = true;
            }
        }
        if (!is_known) {
            return test_timeout.name;
        }
    }
    return null;
}

test {
    _ = @import("suite-config.test.zig");
}
