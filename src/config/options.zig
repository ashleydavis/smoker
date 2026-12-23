//
// Reads smk's command line into an Options value, so main.zig works from named settings and every
// mistake on the command line is reported before any test starts.
//

const std = @import("std");

const assert = std.debug.assert;
const Allocator = std.mem.Allocator;

//
// The most lanes a run may have. Each lane is a running test with its own processes and its own
// output pipe, so the limit keeps a typo such as `--lanes 5000` from exhausting the machine.
//
pub const lanes_max: u32 = 256;

//
// The most copies `--repeat` may start of one test. The isolation check needs two, so the limit
// leaves room for a stronger check while keeping a typo from exhausting the machine.
//
pub const repeat_max: u32 = 64;

//
// The longest timeout a run may set, one day in seconds. A smoke test that needs longer is no
// longer a smoke test, and the limit keeps the deadline arithmetic far from overflow.
//
pub const timeout_seconds_max: u32 = 24 * 60 * 60;

//
// The most selection patterns one command line may hold, so the selection loop has a bound.
//
pub const patterns_max: u32 = 1024;

//
// The most lines of a running test's output `--lines` may show. More than a screen's worth per
// lane leaves no room for the other lanes, so the limit keeps the view readable.
//
pub const output_lines_max: u32 = 100;

//
// The command that lists the tests with their descriptions.
//
pub const list_command = "list";

//
// How smk shows the output of the tests that are running.
//
pub const OutputMode = enum {
    //
    // A block per lane holding the test running in it and the last lines of its output. On a
    // terminal the blocks are redrawn as output arrives; elsewhere each test's last lines follow
    // its result line.
    //
    lanes,
    //
    // Every line of every running test as it arrives, each starting with its lane and test.
    //
    full,
};

//
// Everything the person asked for on the command line. A field left null was not given, so
// run-settings.zig can fall back to the environment and then to smoke.toml.
//
pub const Options = struct {
    //
    // From `--lanes N`: how many tests run at once.
    //
    lanes: ?u32 = null,
    //
    // From `--suite DIR`: the suite directory, as typed, relative to the working directory or
    // absolute. Null means suite-location.zig searches for `smoke-tests/smoke.toml`.
    //
    suite_path: ?[]const u8 = null,
    //
    // From `--list`: print the selected tests and run none.
    //
    is_list: bool = false,
    //
    // From the `list` command: print the selected tests with their descriptions and run none.
    //
    is_list_command: bool = false,
    //
    // From `--repeat N`: how many copies of each selected test start at the same time.
    //
    repeat: u32 = 1,
    //
    // From `--fail-fast`: after the first failure start no more tests and stop the running ones.
    //
    is_fail_fast: bool = false,
    //
    // From `--keep`: keep the directories of tests that passed.
    //
    is_keep: bool = false,
    //
    // From `--timeout SECONDS`: replaces every test timeout in smoke.toml for this run.
    //
    timeout_seconds: ?u32 = null,
    //
    // From `--output lanes|full`: how the output of running tests is shown.
    //
    output_mode: ?OutputMode = null,
    //
    // From `--lines N`: how many lines of each running test's output the lanes view shows.
    //
    output_lines: ?u32 = null,
    //
    // From `--help`: print usage and run no test.
    //
    is_help: bool = false,
    //
    // From `--version`: print the version and run no test.
    //
    is_version: bool = false,
    //
    // The selection patterns, with comma-separated lists split into one pattern each.
    //
    patterns: []const []const u8 = &.{},
};

//
// What parse_options found: the options, or a sentence describing the first mistake, which
// main.zig prints before exiting with the usage error code.
//
pub const ParseResult = union(enum) {
    //
    // The command line was valid.
    //
    options: Options,
    //
    // The first mistake on the command line, as a sentence for the person who typed it.
    //
    usage_error: []const u8,
};

//
// Parses `arguments`, the command line without the program name, into Options.
//
// Options take their value as the next argument (`--lanes 3`) or after an equals sign
// (`--lanes=3`). `--` ends the options, so a test named like an option can still be selected.
// When the first argument that is not an option is `list`, it is the list command rather than a
// pattern; after `--`, `list` selects a test of that name. Allocates from `arena`.
//
pub fn parse_options(arena: Allocator, arguments: []const []const u8) Allocator.Error!ParseResult {
    var options: Options = .{};
    var patterns: std.ArrayList([]const u8) = .empty;
    var is_options_ended = false;
    var argument_index: usize = 0;

    while (argument_index < arguments.len) {
        const argument = arguments[argument_index];
        argument_index += 1;

        if (is_options_ended or !std.mem.startsWith(u8, argument, "-")) {
            const is_first_word = patterns.items.len == 0 and !options.is_list_command;
            if (!is_options_ended and is_first_word and std.mem.eql(u8, argument, list_command)) {
                options.is_list_command = true;
                continue;
            }
            if (try append_patterns(arena, &patterns, argument)) |problem| {
                return .{ .usage_error = problem };
            }
            continue;
        }
        if (std.mem.eql(u8, argument, "--")) {
            is_options_ended = true;
            continue;
        }

        var option_name = argument;
        var inline_value: ?[]const u8 = null;
        if (std.mem.indexOfScalar(u8, argument, '=')) |equals_index| {
            option_name = argument[0..equals_index];
            inline_value = argument[equals_index + 1 ..];
        }

        if (flag_of(option_name)) |flag| {
            if (inline_value != null) {
                return .{ .usage_error = try std.fmt.allocPrint(
                    arena,
                    "The option {s} takes no value.",
                    .{option_name},
                ) };
            }
            set_flag(&options, flag);
            continue;
        }

        const valued = valued_of(option_name) orelse {
            return .{ .usage_error = try std.fmt.allocPrint(
                arena,
                "There is no option {s}.",
                .{option_name},
            ) };
        };

        var value: []const u8 = undefined;
        if (inline_value) |given_value| {
            value = given_value;
        } else {
            if (argument_index == arguments.len) {
                return .{ .usage_error = try std.fmt.allocPrint(
                    arena,
                    "The option {s} needs a value.",
                    .{option_name},
                ) };
            }
            value = arguments[argument_index];
            argument_index += 1;
        }

        if (try set_valued(arena, &options, valued, option_name, value)) |problem| {
            return .{ .usage_error = problem };
        }
    }

    options.patterns = patterns.items;
    assert(options.repeat >= 1);
    assert(options.patterns.len <= patterns_max);
    return .{ .options = options };
}

//
// The options that take no value, so parse_options can know them from the valued ones.
//
const Flag = enum {
    list,
    fail_fast,
    keep,
    help,
    version,
};

//
// The options that take a value.
//
const Valued = enum {
    lanes,
    suite,
    repeat,
    timeout,
    output,
    lines,
};

//
// Names the flag an option name sets, or null when it is not a flag.
//
fn flag_of(option_name: []const u8) ?Flag {
    assert(option_name.len > 0);
    const flags = [_]struct { []const u8, Flag }{
        .{ "--list", .list },
        .{ "--fail-fast", .fail_fast },
        .{ "--keep", .keep },
        .{ "--help", .help },
        .{ "-h", .help },
        .{ "--version", .version },
    };
    for (flags) |entry| {
        if (std.mem.eql(u8, option_name, entry[0])) {
            return entry[1];
        }
    }
    return null;
}

//
// Names the valued option an option name sets, or null when it is not one.
//
fn valued_of(option_name: []const u8) ?Valued {
    assert(option_name.len > 0);
    const valued_options = [_]struct { []const u8, Valued }{
        .{ "--lanes", .lanes },
        .{ "--suite", .suite },
        .{ "--repeat", .repeat },
        .{ "--timeout", .timeout },
        .{ "--output", .output },
        .{ "--lines", .lines },
    };
    for (valued_options) |entry| {
        if (std.mem.eql(u8, option_name, entry[0])) {
            return entry[1];
        }
    }
    return null;
}

//
// Records a flag in `options`.
//
fn set_flag(options: *Options, flag: Flag) void {
    switch (flag) {
        .list => options.is_list = true,
        .fail_fast => options.is_fail_fast = true,
        .keep => options.is_keep = true,
        .help => options.is_help = true,
        .version => options.is_version = true,
    }
}

//
// Records a valued option in `options`, returning a sentence describing a bad value.
//
fn set_valued(
    arena: Allocator,
    options: *Options,
    valued: Valued,
    option_name: []const u8,
    value: []const u8,
) Allocator.Error!?[]const u8 {
    assert(value.len <= std.math.maxInt(u32));
    switch (valued) {
        .suite => {
            if (value.len == 0) {
                return try std.fmt.allocPrint(arena, "The option {s} needs a directory.", .{
                    option_name,
                });
            }
            options.suite_path = value;
        },
        .lanes => {
            const lanes = parse_count(value, lanes_max) orelse {
                return try count_problem(arena, option_name, value, lanes_max);
            };
            options.lanes = lanes;
        },
        .repeat => {
            const repeat = parse_count(value, repeat_max) orelse {
                return try count_problem(arena, option_name, value, repeat_max);
            };
            options.repeat = repeat;
        },
        .timeout => {
            const timeout_seconds = parse_count(value, timeout_seconds_max) orelse {
                return try count_problem(arena, option_name, value, timeout_seconds_max);
            };
            options.timeout_seconds = timeout_seconds;
        },
        .output => {
            options.output_mode = std.meta.stringToEnum(OutputMode, value) orelse {
                return try std.fmt.allocPrint(
                    arena,
                    "The option {s} needs lanes or full, not \"{s}\".",
                    .{ option_name, value },
                );
            };
        },
        .lines => {
            const output_lines = parse_count(value, output_lines_max) orelse {
                return try count_problem(arena, option_name, value, output_lines_max);
            };
            options.output_lines = output_lines;
        },
    }
    return null;
}

//
// Builds the sentence for a count option given a value that is not a whole number in range.
//
fn count_problem(
    arena: Allocator,
    option_name: []const u8,
    value: []const u8,
    count_max: u32,
) Allocator.Error![]const u8 {
    assert(count_max >= 1);
    return std.fmt.allocPrint(
        arena,
        "The option {s} needs a whole number from 1 to {d}, not \"{s}\".",
        .{ option_name, count_max, value },
    );
}

//
// Reads a whole number from 1 to `count_max`, or returns null for anything else.
//
// Shared with run-settings.zig, which reads the same counts from environment variables, so a
// value means the same thing wherever it is given.
//
pub fn parse_count(text: []const u8, count_max: u32) ?u32 {
    assert(count_max >= 1);
    const count = std.fmt.parseInt(u32, text, 10) catch {
        return null;
    };
    if (count < 1) {
        return null;
    }
    if (count > count_max) {
        return null;
    }
    return count;
}

//
// Splits one selection argument on commas and appends each pattern, returning a sentence when a
// pattern is empty or there are too many.
//
fn append_patterns(
    arena: Allocator,
    patterns: *std.ArrayList([]const u8),
    argument: []const u8,
) Allocator.Error!?[]const u8 {
    var pattern_iterator = std.mem.splitScalar(u8, argument, ',');
    while (pattern_iterator.next()) |pattern| {
        if (pattern.len == 0) {
            return try std.fmt.allocPrint(
                arena,
                "The selection \"{s}\" holds an empty pattern.",
                .{argument},
            );
        }
        if (patterns.items.len == patterns_max) {
            return try std.fmt.allocPrint(
                arena,
                "A run takes at most {d} patterns.",
                .{patterns_max},
            );
        }
        try patterns.append(arena, pattern);
    }
    return null;
}

test {
    _ = @import("options.test.zig");
}
