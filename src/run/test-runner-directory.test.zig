//
// Tests test-runner-directory.zig: checks run id formatting, the temporary root, the directory
// names for copies and the directories made and deleted in a temporary directory.
//

const std = @import("std");
const builtin = @import("builtin");
const test_runner_directory = @import("test-runner-directory.zig");
const location_tests = @import("../config/suite-location.test.zig");

const expect = std.testing.expect;
const expectEqualStrings = std.testing.expectEqualStrings;
const io = std.testing.io;

//
// A known time formats as its UTC date and time with the suffix in hex.
//
test "format_run_id formats a known time" {
    var buffer: [test_runner_directory.run_id_length]u8 = undefined;
    //
    // 2026-12-07 04:05:06 UTC.
    //
    const run_id = test_runner_directory.format_run_id(&buffer, 1796616306, 0xa1b2);
    try expectEqualStrings("20261207-040506-a1b2", run_id);

    const padded = test_runner_directory.format_run_id(&buffer, 0, 0x5);
    try expectEqualStrings("19700101-000000-0005", padded);
}

//
// make_run_id gives an id of the fixed length with this year's date in it.
//
test "make_run_id gives a well formed id" {
    var buffer: [test_runner_directory.run_id_length]u8 = undefined;
    const run_id = test_runner_directory.make_run_id(io, &buffer);
    try expect(run_id.len == test_runner_directory.run_id_length);
    try expect(run_id[8] == '-');
    try expect(run_id[15] == '-');
}

//
// TMPDIR is used when set and not empty, resolved against the working directory, and /tmp
// otherwise.
//
test "temp_root prefers a non-empty TMPDIR" {
    //
    // Windows has no /tmp; the next test covers it.
    //
    if (builtin.os.tag == .windows) {
        return error.SkipZigTest;
    }
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var environment = std.process.Environ.Map.init(std.testing.allocator);
    defer environment.deinit();
    const allocator = arena.allocator();

    const unset_root = try test_runner_directory.temp_root(allocator, &environment, "/w");
    try expectEqualStrings("/tmp", unset_root);
    try environment.put("TMPDIR", "");
    const empty_root = try test_runner_directory.temp_root(allocator, &environment, "/w");
    try expectEqualStrings("/tmp", empty_root);
    try environment.put("TMPDIR", "/var/tmp/me/");
    try expectEqualStrings(
        "/var/tmp/me",
        try test_runner_directory.temp_root(allocator, &environment, "/w"),
    );
    try environment.put("TMPDIR", "runs/../tmp");
    try expectEqualStrings(
        "/w/tmp",
        try test_runner_directory.temp_root(allocator, &environment, "/w"),
    );
}

//
// On Windows TMPDIR comes first, then TEMP and TMP, which Windows sets; with none set there is no
// directory to use.
//
test "temp_root on Windows" {
    if (builtin.os.tag != .windows) {
        return error.SkipZigTest;
    }
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var environment = std.process.Environ.Map.init(std.testing.allocator);
    defer environment.deinit();
    const allocator = arena.allocator();

    try std.testing.expectError(
        error.NoTempDirectory,
        test_runner_directory.temp_root(allocator, &environment, "C:\\w"),
    );
    try environment.put("TMP", "C:\\tmp");
    try expectEqualStrings(
        "C:\\tmp",
        try test_runner_directory.temp_root(allocator, &environment, "C:\\w"),
    );
    try environment.put("TEMP", "C:\\temp");
    try expectEqualStrings(
        "C:\\temp",
        try test_runner_directory.temp_root(allocator, &environment, "C:\\w"),
    );
    try environment.put("TMPDIR", "runs");
    try expectEqualStrings(
        "C:\\w\\runs",
        try test_runner_directory.temp_root(allocator, &environment, "C:\\w"),
    );
}

//
// One copy uses the test name; several copies get numbered names.
//
test "test_directory_name numbers copies only when there are several" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    try expectEqualStrings("version", try test_runner_directory.test_directory_name(
        arena.allocator(),
        "version",
        1,
        1,
    ));
    try expectEqualStrings("version-copy-2", try test_runner_directory.test_directory_name(
        arena.allocator(),
        "version",
        2,
        3,
    ));
}

//
// The test runner directory, its setup and tests directories and a test directory with its tmp are
// made, and deleting the test runner directory removes them all.
//
test "run and test directories are made and deleted" {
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

    const root_parent = try location_tests.absolute_path_of(arena.allocator(), &tmp);
    const run = (try test_runner_directory.create_test_runner_directory(
        io,
        arena.allocator(),
        root_parent,
        "20261207-040506-a1b2",
    )).?;
    const taken = try test_runner_directory.create_test_runner_directory(
        io,
        arena.allocator(),
        root_parent,
        "20261207-040506-a1b2",
    );
    try expect(taken == null);
    try expect(std.mem.endsWith(u8, run.root, "/smk-20261207-040506-a1b2"));
    try tmp.dir.access(io, "smk-20261207-040506-a1b2/setup", .{});
    try tmp.dir.access(io, "smk-20261207-040506-a1b2/tests", .{});

    const test_dir = try test_runner_directory.create_test_directory(
        io,
        arena.allocator(),
        &run,
        "version",
    );
    try expect(std.mem.endsWith(u8, test_dir, "/tests/version"));
    try tmp.dir.access(io, "smk-20261207-040506-a1b2/tests/version/tmp", .{});

    try tmp.dir.createDirPath(io, "smk-20261207-040506-a1b2/tests/version/cache/locked");
    const cache = "smk-20261207-040506-a1b2/tests/version/cache";
    try tmp.dir.setFilePermissions(io, cache ++ "/locked", .fromMode(0o000), .{});
    try tmp.dir.setFilePermissions(io, cache, .fromMode(0o555), .{});
    try expect(test_runner_directory.delete_directory(io, run.root) == null);
    try std.testing.expectError(
        error.FileNotFound,
        tmp.dir.access(io, "smk-20261207-040506-a1b2", .{}),
    );
}

//
// A unique test runner directory gets a fresh id each time, so two in a row never share a
// directory.
//
test "create_unique_test_runner_directory makes a new directory each time" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root_parent = try location_tests.absolute_path_of(arena.allocator(), &tmp);

    var first_id: [test_runner_directory.run_id_length]u8 = undefined;
    const first = try test_runner_directory.create_unique_test_runner_directory(
        io,
        arena.allocator(),
        root_parent,
        &first_id,
    );
    var second_id: [test_runner_directory.run_id_length]u8 = undefined;
    const second = try test_runner_directory.create_unique_test_runner_directory(
        io,
        arena.allocator(),
        root_parent,
        &second_id,
    );
    try expect(!std.mem.eql(u8, first.root, second.root));
}

//
// An existing directory is not made; any other failure is passed up.
//
test "is_directory_made" {
    const made: std.Io.Dir.CreateDirPathError!void = {};
    try expect(try test_runner_directory.is_directory_made(made));
    const exists: std.Io.Dir.CreateDirPathError!void = error.PathAlreadyExists;
    try expect(!try test_runner_directory.is_directory_made(exists));
    const refused: std.Io.Dir.CreateDirPathError!void = error.AccessDenied;
    const refused_result = test_runner_directory.is_directory_made(refused);
    try std.testing.expectError(error.AccessDenied, refused_result);
}

//
// error_of gives the error a result holds, or null.
//
test "error_of" {
    const worked: anyerror!void = {};
    try expect(test_runner_directory.error_of(worked) == null);
    const failed: anyerror!void = error.AccessDenied;
    try expect(test_runner_directory.error_of(failed).? == error.AccessDenied);
}

//
// A missing directory to make runs in is made first.
//
test "create_test_runner_directory makes a missing parent" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const tmp_path = try location_tests.absolute_path_of(arena.allocator(), &tmp);
    const root_parent = try std.fs.path.join(arena.allocator(), &.{ tmp_path, "not", "made" });

    const run = try test_runner_directory.create_test_runner_directory(
        io,
        arena.allocator(),
        root_parent,
        "id",
    );
    try expect(run != null);
    //
    // A stat, rather than an access check, because Wine, which runs the Windows tests, does not
    // look up a path relative to a directory for an access check.
    //
    _ = try tmp.dir.statFile(io, "not/made/smk-id/tests", .{});
}
