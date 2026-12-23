//
// Tests options.zig: parses every option in both value forms, the selection patterns and each
// kind of mistake, and checks behaviour when allocation fails.
//

const std = @import("std");
const options_module = @import("options.zig");

const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;
const Allocator = std.mem.Allocator;

//
// Parses a command line that must be valid and returns its options.
//
fn parse_valid(
    arena: *std.heap.ArenaAllocator,
    arguments: []const []const u8,
) !options_module.Options {
    const result = try options_module.parse_options(arena.allocator(), arguments);
    try expect(result == .options);
    return result.options;
}

//
// Parses a command line that must be refused and checks the sentence describing the mistake.
//
fn expect_usage_error(arguments: []const []const u8, expected: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const result = try options_module.parse_options(arena.allocator(), arguments);
    try expect(result == .usage_error);
    try expectEqualStrings(expected, result.usage_error);
}

//
// An empty command line gives the defaults: every field unset and one copy of each test.
//
test "an empty command line gives the defaults" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const options = try parse_valid(&arena, &.{});
    try expectEqual(@as(?u32, null), options.lanes);
    try expectEqual(@as(?u32, null), options.timeout_seconds);
    try expectEqual(@as(?options_module.OutputMode, null), options.output_mode);
    try expectEqual(@as(?u32, null), options.output_lines);
    try expectEqual(@as(?[]const u8, null), options.suite_path);
    try expectEqual(@as(u32, 1), options.repeat);
    try expect(!options.is_list);
    try expect(!options.is_fail_fast);
    try expect(!options.is_keep);
    try expect(!options.is_help);
    try expect(!options.is_version);
    try expectEqual(@as(usize, 0), options.patterns.len);
}

//
// Every valued option is read from the next argument.
//
test "valued options read the next argument" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const options = try parse_valid(&arena, &.{
        "--lanes",  "3",    "--suite", "tests/smoke", "--repeat", "2", "--timeout", "60",
        "--output", "full", "--lines", "8",
    });
    try expectEqual(@as(?u32, 3), options.lanes);
    try expectEqualStrings("tests/smoke", options.suite_path.?);
    try expectEqual(@as(u32, 2), options.repeat);
    try expectEqual(@as(?u32, 60), options.timeout_seconds);
    try expectEqual(@as(?options_module.OutputMode, .full), options.output_mode);
    try expectEqual(@as(?u32, 8), options.output_lines);
}

//
// Every valued option is also read after an equals sign.
//
test "valued options read a value after an equals sign" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const options = try parse_valid(&arena, &.{
        "--lanes=7", "--suite=other", "--repeat=4", "--timeout=5", "--output=lanes", "--lines=2",
    });
    try expectEqual(@as(?u32, 7), options.lanes);
    try expectEqualStrings("other", options.suite_path.?);
    try expectEqual(@as(u32, 4), options.repeat);
    try expectEqual(@as(?u32, 5), options.timeout_seconds);
    try expectEqual(@as(?options_module.OutputMode, .lanes), options.output_mode);
    try expectEqual(@as(?u32, 2), options.output_lines);
}

//
// Every flag sets its field, and `-h` is the same as `--help`.
//
test "flags set their fields" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const options = try parse_valid(&arena, &.{
        "--list", "--fail-fast", "--keep", "--help", "--version",
    });
    try expect(options.is_list);
    try expect(options.is_fail_fast);
    try expect(options.is_keep);
    try expect(options.is_help);
    try expect(options.is_version);

    const short_help = try parse_valid(&arena, &.{"-h"});
    try expect(short_help.is_help);
}

//
// Selections split on commas and keep their order, and options may come between them.
//
test "selections split on commas" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const options = try parse_valid(&arena, &.{ "version,deploy", "--keep", "create-*" });
    try expectEqual(@as(usize, 3), options.patterns.len);
    try expectEqualStrings("version", options.patterns[0]);
    try expectEqualStrings("deploy", options.patterns[1]);
    try expectEqualStrings("create-*", options.patterns[2]);
    try expect(options.is_keep);
}

//
// After `--` every argument is a pattern, even one that starts with a hyphen.
//
test "a double hyphen ends the options" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const options = try parse_valid(&arena, &.{ "--", "--keep", "-odd" });
    try expect(!options.is_keep);
    try expectEqual(@as(usize, 2), options.patterns.len);
    try expectEqualStrings("--keep", options.patterns[0]);
    try expectEqualStrings("-odd", options.patterns[1]);
}

//
// Each kind of mistake is refused with a sentence that names it.
//
test "mistakes are refused with a sentence" {
    try expect_usage_error(&.{"--nope"}, "There is no option --nope.");
    try expect_usage_error(
        &.{ "--output", "some" },
        "The option --output needs lanes or full, not \"some\".",
    );
    try expect_usage_error(
        &.{"--lines=0"},
        "The option --lines needs a whole number from 1 to 100, not \"0\".",
    );
    try expect_usage_error(&.{"--keep=yes"}, "The option --keep takes no value.");
    try expect_usage_error(&.{"--lanes"}, "The option --lanes needs a value.");
    try expect_usage_error(&.{"--suite="}, "The option --suite needs a directory.");
    try expect_usage_error(
        &.{ "--lanes", "0" },
        "The option --lanes needs a whole number from 1 to 256, not \"0\".",
    );
    try expect_usage_error(
        &.{ "--lanes", "257" },
        "The option --lanes needs a whole number from 1 to 256, not \"257\".",
    );
    try expect_usage_error(
        &.{ "--repeat", "many" },
        "The option --repeat needs a whole number from 1 to 64, not \"many\".",
    );
    try expect_usage_error(
        &.{ "--timeout", "-5" },
        "The option --timeout needs a whole number from 1 to 86400, not \"-5\".",
    );
    try expect_usage_error(&.{"a,,b"}, "The selection \"a,,b\" holds an empty pattern.");
    try expect_usage_error(&.{","}, "The selection \",\" holds an empty pattern.");
}

//
// More patterns than the limit are refused rather than read without bound.
//
test "too many patterns are refused" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const pattern_count = options_module.patterns_max + 1;
    const arguments = try arena.allocator().alloc([]const u8, pattern_count);
    for (arguments) |*argument| {
        argument.* = "x";
    }
    const result = try options_module.parse_options(arena.allocator(), arguments);
    try expect(result == .usage_error);
    try expectEqualStrings("A run takes at most 1024 patterns.", result.usage_error);
}

//
// parse_count accepts only whole numbers from 1 to the limit.
//
test "parse_count accepts whole numbers in range" {
    try expectEqual(@as(?u32, 1), options_module.parse_count("1", 5));
    try expectEqual(@as(?u32, 5), options_module.parse_count("5", 5));
    try expectEqual(@as(?u32, null), options_module.parse_count("6", 5));
    try expectEqual(@as(?u32, null), options_module.parse_count("0", 5));
    try expectEqual(@as(?u32, null), options_module.parse_count("", 5));
    try expectEqual(@as(?u32, null), options_module.parse_count("2.5", 5));
}

//
// Parses a command line that allocates on every path that can, for checkAllAllocationFailures.
//
fn parse_with_allocator(allocator: Allocator, arguments: []const []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();

    _ = try options_module.parse_options(arena.allocator(), arguments);
}

//
// Every allocation parse_options makes, on the valid path and on each error path, can fail without
// a leak or a crash.
//
test "parse_options survives every allocation failure" {
    const command_lines = [_][]const []const u8{
        &.{ "a,b", "c", "--lanes", "2" },
        &.{"--nope"},
        &.{"--keep=yes"},
        &.{"--lanes"},
        &.{"--suite="},
        &.{ "--lanes", "0" },
        &.{"a,,b"},
    };
    for (command_lines) |arguments| {
        try std.testing.checkAllAllocationFailures(
            std.testing.allocator,
            parse_with_allocator,
            .{arguments},
        );
    }
}

//
// `list` as the first word that is not an option is the list command, and the words after it are
// the selection.
//
test "list is a command before a selection" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const options = try parse_valid(&arena, &.{ "--lanes", "2", "list", "version", "list" });
    try expect(options.is_list_command);
    try expectEqual(@as(usize, 2), options.patterns.len);
    try expectEqualStrings("version", options.patterns[0]);
    try expectEqualStrings("list", options.patterns[1]);
}

//
// `list` after a pattern, or after `--`, selects a test called list.
//
test "list after a pattern or after -- is a test name" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const after_pattern = try parse_valid(&arena, &.{ "version", "list" });
    try expect(!after_pattern.is_list_command);
    try expectEqual(@as(usize, 2), after_pattern.patterns.len);

    const after_end = try parse_valid(&arena, &.{ "--", "list" });
    try expect(!after_end.is_list_command);
    try expectEqualStrings("list", after_end.patterns[0]);
}
