//
// Turns the patterns on the smk command line into the list of tests a run starts, so `smk`,
// `smk version`, `smk 'create-*'` and `smk 3` each run the tests the person meant.
//

const std = @import("std");
const glob = @import("glob.zig");

const assert = std.debug.assert;
const Allocator = std.mem.Allocator;

//
// What select_tests found: the selected test names, or the first pattern that matched no test so
// main.zig can name it in the error before any test starts.
//
pub const Selection = union(enum) {
    //
    // The selected names, in the order of `test_names`, each once however many patterns matched it.
    //
    names: []const []const u8,
    //
    // A pattern that matched no test. A run with an unmatched pattern starts nothing, because a
    // typo would otherwise pass as a run of the tests the other patterns matched.
    //
    unmatched_pattern: []const u8,
};

//
// Selects the tests that `patterns` match from `test_names`, the suite's tests in run order.
//
// No patterns selects every test. Each pattern is a name, a glob (`create-*`) or a bare number,
// which matches tests whose name starts with that number and a hyphen (`3` matches
// `3-long-task`). The result keeps the order of `test_names`, so the order tests start in is the
// suite's order whatever order the patterns were typed in. Allocates from `arena`.
//
pub fn select_tests(
    arena: Allocator,
    test_names: []const []const u8,
    patterns: []const []const u8,
) Allocator.Error!Selection {
    if (patterns.len == 0) {
        return .{ .names = test_names };
    }

    const is_selected = try arena.alloc(bool, test_names.len);
    @memset(is_selected, false);

    for (patterns) |pattern| {
        assert(pattern.len > 0);
        //
        // A pattern that is a test's whole name selects that test alone, so a test named `10`
        // can be picked without the number rule also picking `10-long-task`.
        //
        if (index_of_name(test_names, pattern)) |exact_index| {
            is_selected[exact_index] = true;
            continue;
        }
        var has_match = false;
        for (test_names, 0..) |test_name, test_index| {
            if (is_pattern_match(pattern, test_name)) {
                is_selected[test_index] = true;
                has_match = true;
            }
        }
        if (!has_match) {
            return .{ .unmatched_pattern = pattern };
        }
    }

    var names: std.ArrayList([]const u8) = .empty;
    for (test_names, is_selected) |test_name, is_test_selected| {
        if (is_test_selected) {
            try names.append(arena, test_name);
        }
    }
    assert(names.items.len > 0);
    assert(names.items.len <= test_names.len);
    return .{ .names = names.items };
}

//
// Returns the index of the test named exactly `name`, or null when there is none.
//
fn index_of_name(test_names: []const []const u8, name: []const u8) ?usize {
    for (test_names, 0..) |test_name, test_index| {
        if (std.mem.eql(u8, test_name, name)) {
            return test_index;
        }
    }
    return null;
}

//
// Reports whether one pattern selects one test name, for select_tests. A pattern of digits only
// matches the number prefix of a numbered test as well as the glob match every pattern gets.
//
pub fn is_pattern_match(pattern: []const u8, test_name: []const u8) bool {
    assert(pattern.len > 0);
    if (glob.is_glob_match(pattern, test_name)) {
        return true;
    }
    if (!is_number(pattern)) {
        return false;
    }
    if (test_name.len <= pattern.len) {
        return false;
    }
    if (!std.mem.startsWith(u8, test_name, pattern)) {
        return false;
    }
    return test_name[pattern.len] == '-';
}

//
// Reports whether text is one or more ASCII digits, so is_pattern_match can tell a test number
// from a name.
//
fn is_number(text: []const u8) bool {
    assert(text.len > 0);
    for (text) |text_char| {
        if (!std.ascii.isDigit(text_char)) {
            return false;
        }
    }
    return true;
}

test {
    _ = @import("selection.test.zig");
}
