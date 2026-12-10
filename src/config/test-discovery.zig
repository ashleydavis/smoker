//
// Lists the tests in a suite directory in the order they start, so every run of a suite starts
// its tests in the same order on every machine.
//

const std = @import("std");

const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Io = std.Io;

//
// The script that makes a directory a test.
//
pub const test_script_name = "test.sh";

//
// The directory of shell helpers the tests source. It is skipped even if it holds a test.sh, so a
// helper library can never run as a test.
//
pub const library_directory_name = "lib";

//
// The most tests a suite may hold, so the listing has a bound.
//
pub const tests_max: u32 = 10_000;

//
// What discover_tests found: the test names in run order, or a sentence describing a directory
// smk cannot use as a test.
//
pub const Discovery = union(enum) {
    //
    // The test names, in run order.
    //
    names: []const []const u8,
    //
    // The first problem found, for the person who ran smk.
    //
    problem: []const u8,
};

//
// Lists every directory in the suite at `suite_path` that holds a test.sh, skipping `lib/`, and
// sorts them with is_name_before. Allocates from `arena`.
//
pub fn discover_tests(io: Io, arena: Allocator, suite_path: []const u8) !Discovery {
    assert(std.fs.path.isAbsolute(suite_path));

    var suite_dir = try Io.Dir.openDirAbsolute(io, suite_path, .{
        .iterate = true,
    });
    defer suite_dir.close(io);

    var names: std.ArrayList([]const u8) = .empty;
    var iterator = suite_dir.iterate();
    while (try iterator.next(io)) |entry| {
        if (entry.kind != .directory) {
            continue;
        }
        if (std.mem.eql(u8, entry.name, library_directory_name)) {
            continue;
        }
        const script_path = try std.fs.path.join(arena, &.{ entry.name, test_script_name });
        //
        // A stat, rather than an access check, because Wine, which runs smk's Windows build in
        // its tests, does not look up a path relative to a directory for an access check.
        //
        _ = suite_dir.statFile(io, script_path, .{}) catch |err| switch (err) {
            error.FileNotFound => continue,
            else => return err,
        };
        if (!is_test_name(entry.name)) {
            return .{ .problem = try std.fmt.allocPrint(
                arena,
                "The test directory \"{s}\" in {s} has a character smk cannot select. " ++
                    "Name test directories with letters, digits, '-', '_' and '.'.",
                .{ entry.name, suite_path },
            ) };
        }
        if (names.items.len == tests_max) {
            return .{ .problem = try std.fmt.allocPrint(
                arena,
                "The suite {s} has more than {d} tests.",
                .{ suite_path, tests_max },
            ) };
        }
        try names.append(arena, try arena.dupe(u8, entry.name));
    }

    std.mem.sort([]const u8, names.items, {}, is_name_before_for_sort);
    assert(names.items.len <= tests_max);
    return .{ .names = names.items };
}

//
// Reports whether `name` is a test name smk can select: letters, digits, '-', '_' and '.', so a
// comma, a space or a wildcard character can never make a test impossible to select by name.
//
pub fn is_test_name(name: []const u8) bool {
    assert(name.len > 0);
    for (name) |name_char| {
        if (std.ascii.isAlphanumeric(name_char)) {
            continue;
        }
        if (name_char == '-' or name_char == '_' or name_char == '.') {
            continue;
        }
        return false;
    }
    return true;
}

//
// Adapts is_name_before to the signature std.mem.sort takes.
//
fn is_name_before_for_sort(_: void, left: []const u8, right: []const u8) bool {
    return is_name_before(left, right);
}

//
// Reports whether the test `left` starts before the test `right`.
//
// Names that both start with a number are ordered by that number first, so `2-short-task` starts
// before `10-pickers`. Every other pair, and two names with equal numbers, are ordered byte by
// byte.
//
pub fn is_name_before(left: []const u8, right: []const u8) bool {
    const left_digits = leading_digit_count(left);
    const right_digits = leading_digit_count(right);
    if (left_digits > 0 and right_digits > 0) {
        const left_number = trim_leading_zeros(left[0..left_digits]);
        const right_number = trim_leading_zeros(right[0..right_digits]);
        if (left_number.len != right_number.len) {
            return left_number.len < right_number.len;
        }
        const number_order = std.mem.order(u8, left_number, right_number);
        if (number_order != .eq) {
            return number_order == .lt;
        }
    }
    return std.mem.order(u8, left, right) == .lt;
}

//
// Counts the ASCII digits at the start of `text`.
//
fn leading_digit_count(text: []const u8) usize {
    var count: usize = 0;
    while (count < text.len and std.ascii.isDigit(text[count])) {
        count += 1;
    }
    assert(count <= text.len);
    return count;
}

//
// Drops the zeros at the start of a run of digits, keeping one digit, so `007` and `7` compare as
// the same number however many digits it has.
//
fn trim_leading_zeros(digits: []const u8) []const u8 {
    assert(digits.len > 0);
    var start: usize = 0;
    while (start + 1 < digits.len and digits[start] == '0') {
        start += 1;
    }
    assert(start < digits.len);
    return digits[start..];
}

test {
    _ = @import("test-discovery.test.zig");
}
