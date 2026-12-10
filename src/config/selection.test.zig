//
// Tests selection.zig: checks every kind of pattern against a suite's names, the order and
// uniqueness of the result, the unmatched-pattern report and behaviour when allocation fails.
//

const std = @import("std");
const selection = @import("selection.zig");

const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;
const Allocator = std.mem.Allocator;

//
// The suite every test below selects from, in run order.
//
const test_names = [_][]const u8{
    "1-reply",
    "3-long-task",
    "10-pickers",
    "create-component",
    "create-config",
    "version",
};

//
// Runs select_tests on an arena over the testing allocator, so a leak in the arena's use fails
// the test and the result stays valid until `arena` is freed.
//
fn select(
    arena: *std.heap.ArenaAllocator,
    patterns: []const []const u8,
) Allocator.Error!selection.Selection {
    return selection.select_tests(arena.allocator(), &test_names, patterns);
}

//
// Checks a selection holds exactly the expected names, in order.
//
fn expect_names(result: selection.Selection, expected: []const []const u8) !void {
    try expect(result == .names);
    try expectEqual(expected.len, result.names.len);
    for (expected, result.names) |expected_name, actual_name| {
        try expectEqualStrings(expected_name, actual_name);
    }
}

//
// No patterns selects the whole suite in its own order.
//
test "no patterns selects every test" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    try expect_names(try select(&arena, &.{}), &test_names);
}

//
// A name selects its one test.
//
test "a name selects one test" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    try expect_names(try select(&arena, &.{"version"}), &.{"version"});
}

//
// A glob selects every test it matches, and the result follows suite order, not pattern order.
//
test "patterns keep suite order and select each test once" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const result = try select(&arena, &.{ "version", "create-*", "create-config" });
    try expect_names(result, &.{ "create-component", "create-config", "version" });
}

//
// A bare number selects the test with that number prefix and no other: `1` must not select
// `10-pickers`.
//
test "a number selects the test with that number prefix" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    try expect_names(try select(&arena, &.{"1"}), &.{"1-reply"});
    try expect_names(try select(&arena, &.{"10"}), &.{"10-pickers"});
}

//
// A pattern that is a test's whole name selects that test alone, even when it is a number other
// tests start with.
//
test "a whole name beats the number rule" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const names = [_][]const u8{ "10", "10-pickers" };
    const result = try selection.select_tests(arena.allocator(), &names, &.{"10"});
    try expect_names(result, &.{"10"});
}

//
// A pattern that matches nothing is reported, even when other patterns match.
//
test "an unmatched pattern is reported" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const result = try select(&arena, &.{ "version", "deploy" });
    try expect(result == .unmatched_pattern);
    try expectEqualStrings("deploy", result.unmatched_pattern);
}

//
// is_pattern_match handles every number case: a number with no hyphen after it, a number longer
// than the name and a number that is not the name's prefix.
//
test "is_pattern_match number cases" {
    try expect(selection.is_pattern_match("3", "3-long-task"));
    try expect(!selection.is_pattern_match("3", "33-other"));
    try expect(selection.is_pattern_match("3", "3"));
    try expect(!selection.is_pattern_match("12", "1"));
    try expect(!selection.is_pattern_match("4", "3-long-task"));
    try expect(!selection.is_pattern_match("3", "3x"));
    try expect(!selection.is_pattern_match("version", "versions"));
}

//
// Runs a selection that allocates, for checkAllAllocationFailures.
//
fn select_with_allocator(allocator: Allocator) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();

    const result = try selection.select_tests(arena.allocator(), &test_names, &.{"create-*"});
    try expect(result == .names);
}

//
// Every allocation select_tests makes can fail without a leak or a crash.
//
test "select_tests survives every allocation failure" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, select_with_allocator, .{});
}
