//
// Tests test-discovery.zig: builds suites in a temporary directory and checks which directories
// become tests, the run order, the name rules, the size limit and an unreadable test directory.
//

const std = @import("std");
const builtin = @import("builtin");
const test_discovery = @import("test-discovery.zig");
const location_tests = @import("suite-location.test.zig");

const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;
const io = std.testing.io;

//
// Only directories with a test.sh become tests. lib/, plain files and empty directories do not,
// and numbered names sort by number.
//
test "discover_tests lists test directories in run order" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try location_tests.write_empty_file(tmp.dir, "10-pickers/test.sh");
    try location_tests.write_empty_file(tmp.dir, "2-short-task/test.sh");
    try location_tests.write_empty_file(tmp.dir, "version/test.sh");
    try location_tests.write_empty_file(tmp.dir, "lib/test.sh");
    try location_tests.write_empty_file(tmp.dir, "fixtures/data.txt");
    try location_tests.write_empty_file(tmp.dir, "smoke.toml");

    const root = try location_tests.absolute_path_of(arena.allocator(), &tmp);
    const discovery = try test_discovery.discover_tests(io, arena.allocator(), root);
    try expect(discovery == .names);
    try expectEqual(@as(usize, 3), discovery.names.len);
    try expectEqualStrings("2-short-task", discovery.names[0]);
    try expectEqualStrings("10-pickers", discovery.names[1]);
    try expectEqualStrings("version", discovery.names[2]);
}

//
// A test directory whose name smk could not select is a problem naming the directory.
//
test "discover_tests refuses a name with a comma" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try location_tests.write_empty_file(tmp.dir, "a,b/test.sh");
    const root = try location_tests.absolute_path_of(arena.allocator(), &tmp);
    const discovery = try test_discovery.discover_tests(io, arena.allocator(), root);
    try expect(discovery == .problem);
    try expect(std.mem.startsWith(u8, discovery.problem, "The test directory \"a,b\""));
}

//
// A suite with more tests than the limit is a problem rather than a run without bound.
//
test "discover_tests refuses a suite over the size limit" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    var test_index: u32 = 0;
    while (test_index <= test_discovery.tests_max) : (test_index += 1) {
        var path_buffer: [64]u8 = undefined;
        const path = try std.fmt.bufPrint(&path_buffer, "t{d}/test.sh", .{test_index});
        try location_tests.write_empty_file(tmp.dir, path);
    }
    const root = try location_tests.absolute_path_of(arena.allocator(), &tmp);
    const discovery = try test_discovery.discover_tests(io, arena.allocator(), root);
    try expect(discovery == .problem);
    try expect(std.mem.endsWith(u8, discovery.problem, "has more than 10000 tests."));
}

//
// A test directory smk may not read is an error, because smk cannot tell whether it is a test.
//
test "discover_tests passes up a permission error" {
    //
    // The test locks a directory with permission bits, which Windows does not have.
    //
    if (builtin.os.tag == .windows) {
        return error.SkipZigTest;
    }
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try location_tests.write_empty_file(tmp.dir, "locked/test.sh");
    try tmp.dir.setFilePermissions(io, "locked", .fromMode(0o000), .{});
    defer tmp.dir.setFilePermissions(io, "locked", .fromMode(0o755), .{}) catch |err| {
        std.debug.panic("could not unlock the test directory: {s}", .{@errorName(err)});
    };

    const root = try location_tests.absolute_path_of(arena.allocator(), &tmp);
    const result = test_discovery.discover_tests(io, arena.allocator(), root);
    try std.testing.expectError(error.AccessDenied, result);
}

//
// is_test_name accepts letters, digits, hyphens, underscores and dots only.
//
test "is_test_name" {
    try expect(test_discovery.is_test_name("create-component_2.v1"));
    try expect(!test_discovery.is_test_name("a b"));
    try expect(!test_discovery.is_test_name("a*"));
    try expect(!test_discovery.is_test_name("a,b"));
}

//
// Numbers compare as numbers whatever their width, equal numbers fall back to the whole name, and
// names without numbers compare byte by byte.
//
test "is_name_before orders by number then by name" {
    try expect(test_discovery.is_name_before("2-a", "10-a"));
    try expect(!test_discovery.is_name_before("10-a", "2-a"));
    try expect(test_discovery.is_name_before("007-a", "8-a"));
    try expect(test_discovery.is_name_before("3-a", "3-b"));
    try expect(test_discovery.is_name_before("03-a", "3-a"));
    try expect(test_discovery.is_name_before("12-a", "13-a"));
    try expect(!test_discovery.is_name_before("13-a", "12-a"));
    try expect(test_discovery.is_name_before("1-a", "apple"));
    try expect(test_discovery.is_name_before("apple", "banana"));
    try expect(!test_discovery.is_name_before("same", "same"));
    try expect(test_discovery.is_name_before("0-a", "00-a") or
        test_discovery.is_name_before("00-a", "0-a"));
}
