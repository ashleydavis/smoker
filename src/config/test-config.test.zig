//
// Tests for test-config.zig: reading each test's test.toml, with and without the file, and the
// sentence a file smk cannot read gives.
//

const std = @import("std");
const test_config = @import("test-config.zig");

const testing = std.testing;
const Io = std.Io;

test "parse_test_config reads a description and what is expected" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const result = try test_config.parse_test_config(
        arena,
        "version",
        "description = \"Prints the version.\"\nexpected = \"Exit code 0.\"",
    );
    try testing.expectEqualStrings("Prints the version.", result.config.description.?);
    try testing.expectEqualStrings("Exit code 0.", result.config.expected.?);
}

test "parse_test_config leaves out the fields the file leaves out" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const result = try test_config.parse_test_config(arena, "version", "");
    try testing.expect(result.config.description == null);
    try testing.expect(result.config.expected == null);
}

test "parse_test_config names the test and the field it does not know" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const result = try test_config.parse_test_config(
        arena,
        "version",
        "descripton = \"Prints the version.\"",
    );
    try testing.expectEqualStrings(
        "version/test.toml: smk has no setting descripton.",
        result.problem,
    );
}

test "read_test_configs reads each test's file and gives a test without one no metadata" {
    const io = testing.io;
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.createDirPath(io, "with-file");
    try tmp.dir.createDirPath(io, "without-file");
    try tmp.dir.writeFile(io, .{
        .sub_path = "with-file/test.toml",
        .data = "description = \"Has a file.\"",
    });
    const suite_path = try tmp.dir.realPathFileAlloc(io, ".", arena);

    const names = [_][]const u8{ "with-file", "without-file" };
    const result = try test_config.read_test_configs(io, arena, suite_path, &names);
    try testing.expectEqual(@as(usize, 2), result.configs.len);
    try testing.expectEqualStrings("Has a file.", result.configs[0].description.?);
    try testing.expect(result.configs[1].description == null);
}

test "read_test_configs stops at the first file it cannot read" {
    const io = testing.io;
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.createDirPath(io, "broken");
    try tmp.dir.writeFile(io, .{ .sub_path = "broken/test.toml", .data = "description = 3" });
    const suite_path = try tmp.dir.realPathFileAlloc(io, ".", arena);

    const names = [_][]const u8{"broken"};
    const result = try test_config.read_test_configs(io, arena, suite_path, &names);
    try testing.expectEqualStrings(
        "broken/test.toml: description must be text in quotes, not a whole number.",
        result.problem,
    );
}

test "read_test_configs passes on an error other than a missing file" {
    const io = testing.io;
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    //
    // A directory where the file should be cannot be read as a file.
    //
    try tmp.dir.createDirPath(io, "odd/test.toml");
    const suite_path = try tmp.dir.realPathFileAlloc(io, ".", arena);

    const names = [_][]const u8{"odd"};
    try testing.expectError(
        error.IsDir,
        test_config.read_test_configs(io, arena, suite_path, &names),
    );
}

//
// Parses one test.toml text for checkAllAllocationFailures.
//
fn parse_with_allocator(allocator: std.mem.Allocator, source: []const u8) !void {
    var arena_state = std.heap.ArenaAllocator.init(allocator);
    defer arena_state.deinit();

    _ = try test_config.parse_test_config(arena_state.allocator(), "version", source);
}

//
// Every allocation on the valid path and on the problem path can fail without a leak or crash.
//
test "parse_test_config survives every allocation failure" {
    const sources = [_][]const u8{
        "description = \"Prints the version.\"\nexpected = \"Exit code 0.\"",
        "descripton = \"Misspelt.\"",
    };
    for (sources) |source| {
        try testing.checkAllAllocationFailures(testing.allocator, parse_with_allocator, .{source});
    }
}
