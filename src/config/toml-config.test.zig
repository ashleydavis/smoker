//
// Tests for toml-config.zig: turning parsed TOML into structs, and the sentence each mistake gives.
//

const std = @import("std");
const toml_config = @import("toml-config.zig");

const testing = std.testing;

//
// An enum field's values, for the tests below.
//
const Mode = enum { lanes, full };

//
// A named value, as an entry of a list of tables.
//
const Pair = struct {
    //
    // The name, which the file has to give.
    //
    name: []const u8,
    //
    // The value, which the file has to give.
    //
    value: []const u8,
};

//
// A struct with a field of every kind the decoder reads.
//
const Settings = struct {
    //
    // A whole number with a default.
    //
    count: u32 = 5,
    //
    // An optional enum.
    //
    mode: ?Mode = null,
    //
    // Optional text.
    //
    note: ?[]const u8 = null,
    //
    // A list of text.
    //
    names: []const []const u8 = &.{},
    //
    // A list of tables.
    //
    pairs: []const Pair = &.{},
};

//
// Reads `source` as Settings, which has to succeed.
//
fn read_valid(arena: std.mem.Allocator, source: []const u8) !Settings {
    return switch (try toml_config.read(Settings, arena, "smoke.toml", source)) {
        .value => |value| value,
        .problem => |problem| {
            std.debug.print("unexpected problem: {s}\n", .{problem});
            return error.TestUnexpectedResult;
        },
    };
}

//
// Reads `source` as Settings, which has to fail with exactly `expected`.
//
fn expect_problem(source: []const u8, expected: []const u8) !void {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const result = try toml_config.read(Settings, arena_state.allocator(), "smoke.toml", source);
    try testing.expectEqualStrings(expected, result.problem);
}

test "read takes every kind of field" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();

    const settings = try read_valid(arena_state.allocator(),
        \\# A comment.
        \\count = 7
        \\mode = "full"
        \\note = """
        \\First line.
        \\Second line.
        \\"""
        \\names = ["A", 'B']
        \\
        \\[[pairs]]
        \\name = "X"
        \\value = "1"
        \\
        \\[[pairs]]
        \\name = "Y"
        \\value = "2"
        \\
    );
    try testing.expectEqual(@as(u32, 7), settings.count);
    try testing.expectEqual(Mode.full, settings.mode.?);
    try testing.expectEqualStrings("First line.\nSecond line.\n", settings.note.?);
    try testing.expectEqual(@as(usize, 2), settings.names.len);
    try testing.expectEqualStrings("A", settings.names[0]);
    try testing.expectEqualStrings("B", settings.names[1]);
    try testing.expectEqual(@as(usize, 2), settings.pairs.len);
    try testing.expectEqualStrings("X", settings.pairs[0].name);
    try testing.expectEqualStrings("1", settings.pairs[0].value);
    try testing.expectEqualStrings("Y", settings.pairs[1].name);
}

test "read gives every field its default for an empty file" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();

    for ([_][]const u8{ "", "# Only a comment.\n" }) |source| {
        const settings = try read_valid(arena_state.allocator(), source);
        try testing.expectEqual(@as(u32, 5), settings.count);
        try testing.expect(settings.mode == null);
        try testing.expect(settings.note == null);
        try testing.expectEqual(@as(usize, 0), settings.names.len);
        try testing.expectEqual(@as(usize, 0), settings.pairs.len);
    }
}

test "read names the first field smk does not have" {
    try expect_problem("cont = 7\nbad = 1\n", "smoke.toml: smk has no setting bad.");
    try expect_problem(
        "[[pairs]]\nname = \"X\"\nvalue = \"1\"\nvaleu = \"2\"\n",
        "smoke.toml: smk has no setting pairs[0].valeu.",
    );
}

test "read names a field with the wrong kind of value" {
    try expect_problem("count = \"7\"\n", "smoke.toml: count must be a whole number, not text.");
    try expect_problem(
        "count = 1.5\n",
        "smoke.toml: count must be a whole number, not a decimal number.",
    );
    try expect_problem("count = -1\n", "smoke.toml: count is -1; it must be from 0 to 4294967295.");
    try expect_problem(
        "count = 1979-05-27\n",
        "smoke.toml: count must be a whole number, not a date.",
    );
    try expect_problem(
        "count = 07:32:00\n",
        "smoke.toml: count must be a whole number, not a time.",
    );
    try expect_problem(
        "count = 1979-05-27T07:32:00Z\n",
        "smoke.toml: count must be a whole number, not a date and time.",
    );
    try expect_problem(
        "mode = \"fast\"\n",
        "smoke.toml: mode must be \"lanes\" or \"full\", not \"fast\".",
    );
    try expect_problem(
        "mode = true\n",
        "smoke.toml: mode must be \"lanes\" or \"full\", not true or false.",
    );
    try expect_problem(
        "note = 3\n",
        "smoke.toml: note must be text in quotes, not a whole number.",
    );
    try expect_problem("names = \"A\"\n", "smoke.toml: names must be a list, not text.");
    try expect_problem("pairs = [\"X\"]\n", "smoke.toml: pairs[0] must be a table, not text.");
    try expect_problem("[pairs]\n", "smoke.toml: pairs must be a list, not a table.");
    try expect_problem("[[pairs]]\nname = \"X\"\n", "smoke.toml: pairs[0].value is missing.");
}

test "read gives the line and column of TOML it cannot parse" {
    try expect_problem(
        "count = 1\nnote = \"open\n",
        "smoke.toml is not valid TOML at line 2, column 13.",
    );
}

//
// Reads one text for checkAllAllocationFailures.
//
fn read_with_allocator(allocator: std.mem.Allocator, source: []const u8) !void {
    var arena_state = std.heap.ArenaAllocator.init(allocator);
    defer arena_state.deinit();

    _ = try toml_config.read(Settings, arena_state.allocator(), "smoke.toml", source);
}

//
// Every allocation on the valid path and on each problem path can fail without a leak or crash.
//
test "read survives every allocation failure" {
    const sources = [_][]const u8{
        "count = 7\nnames = [\"A\"]\n[[pairs]]\nname = \"X\"\nvalue = \"Y\"\n",
        "cont = 7\n",
        "note = \"open\n",
        "count = -1\n",
    };
    for (sources) |source| {
        try testing.checkAllAllocationFailures(testing.allocator, read_with_allocator, .{source});
    }
}
