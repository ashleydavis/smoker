//
// Tests failure-report.zig: lists a test directory made in a temporary directory, picks out its
// temporary directory and its logs, and writes the details of failed jobs into memory.
//

const std = @import("std");
const builtin = @import("builtin");
const failure_report = @import("failure-report.zig");
const lane_scheduler = @import("../run/lane-scheduler.zig");
const report = @import("report.zig");
const location_tests = @import("../config/suite-location.test.zig");

const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;
const io = std.testing.io;

//
// Writes `data` to `sub_path` in `dir`, making its parent directories.
//
fn write_file(dir: std.Io.Dir, sub_path: []const u8, data: []const u8) !void {
    if (std.fs.path.dirname(sub_path)) |parent| {
        try dir.createDirPath(io, parent);
    }
    try dir.writeFile(io, .{
        .sub_path = sub_path,
        .data = data,
    });
}

//
// Builds a test directory like the one a failed test leaves: its output.log, a log of its own, and
// a temporary directory holding a file, a log in a subdirectory, a link to nowhere and, when
// `is_locked` is set, a directory smk may not open.
//
fn make_test_directory(dir: std.Io.Dir, is_locked: bool) !void {
    try write_file(dir, "output.log", "the test failed\n");
    try write_file(dir, "server.log", "listening");
    try write_file(dir, "notes.txt", "not a log");
    try write_file(dir, "tmp/data.json", "{}");
    try write_file(dir, "tmp/sub/worker.log", "worker started\n");
    try dir.symLink(io, "missing-target", "tmp/dangling", .{});
    if (is_locked) {
        try dir.createDirPath(io, "tmp/locked");
        try dir.setFilePermissions(io, "tmp/locked", .fromMode(0o000), .{});
    }
}

//
// Gives the locked directory its permissions back, so the temporary directory can be deleted.
//
fn unlock(dir: std.Io.Dir) void {
    dir.setFilePermissions(io, "tmp/locked", .fromMode(0o700), .{}) catch {};
}

//
// Reports whether the tests run as root, which may open any directory.
//
fn is_root() bool {
    return std.c.geteuid() == 0;
}

//
// A listing holds every file and directory at any depth, sorted, with file sizes, a link to
// nowhere without a size, and the error from a directory smk could not open.
//
test "list_directory lists a test directory" {
    //
    // The test makes a symbolic link and locks a directory with permission bits, which Windows
    // allows only with extra rights or not at all.
    //
    if (builtin.os.tag == .windows) {
        return error.SkipZigTest;
    }
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try make_test_directory(tmp.dir, true);
    defer unlock(tmp.dir);
    const path = try location_tests.absolute_path_of(arena.allocator(), &tmp);

    const listing = try failure_report.list_directory(
        io,
        arena.allocator(),
        std.testing.allocator,
        path,
    );
    var paths: std.ArrayList(u8) = .empty;
    for (listing.entries) |entry| {
        try paths.appendSlice(arena.allocator(), entry.path);
        try paths.append(arena.allocator(), ' ');
    }
    try expectEqualStrings(
        "notes.txt output.log server.log tmp tmp/dangling tmp/data.json tmp/locked tmp/sub " ++
            "tmp/sub/worker.log ",
        paths.items,
    );
    try expectEqual(@as(?u64, 16), listing.entries[1].size);
    try expectEqual(@as(?u64, null), listing.entries[4].size);
    try expect(listing.entries[3].is_directory);
    if (!is_root()) {
        try expectEqual(@as(?anyerror, error.AccessDenied), listing.problem);
    }
}

//
// A directory that cannot be opened gives an empty listing and the error.
//
test "list_directory of a missing directory" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try location_tests.absolute_path_of(arena.allocator(), &tmp);
    const missing = try std.fs.path.join(arena.allocator(), &.{ path, "missing" });

    const listing = try failure_report.list_directory(
        io,
        arena.allocator(),
        std.testing.allocator,
        missing,
    );
    try expectEqual(@as(usize, 0), listing.entries.len);
    try expectEqual(@as(?anyerror, error.FileNotFound), listing.problem);
}

//
// A step of a walk is its entry, the end of the walk, or a read that failed, whose error is kept
// while the walk goes on.
//
test "walk_step" {
    var problem: ?anyerror = null;
    try expectEqual(@as(??std.Io.Dir.Walker.Entry, null), failure_report.walk_step(
        null,
        &problem,
    ));
    try expectEqual(@as(?anyerror, null), problem);
    const failed = failure_report.walk_step(error.AccessDenied, &problem);
    try expect(failed != null);
    try expect(failed.? == null);
    try expectEqual(@as(?anyerror, error.AccessDenied), problem);
}

//
// The logs printed after output.log are the other files whose names end in `.log`.
//
test "is_extra_log" {
    try expect(failure_report.is_extra_log(&.{
        .path = "tmp/server.log",
        .is_directory = false,
        .size = 3,
    }));
    try expect(!failure_report.is_extra_log(&.{
        .path = "output.log",
        .is_directory = false,
        .size = 3,
    }));
    try expect(!failure_report.is_extra_log(&.{
        .path = "logs.log",
        .is_directory = true,
        .size = null,
    }));
    try expect(!failure_report.is_extra_log(&.{
        .path = "notes.txt",
        .is_directory = false,
        .size = 3,
    }));
}

//
// The temporary directory's entries are the ones under `tmp/`, with that taken off their paths.
//
test "temp_dir_entries" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const entries = [_]report.ListingEntry{
        .{ .path = "output.log", .is_directory = false, .size = 1 },
        .{ .path = "tmp", .is_directory = true, .size = null },
        .{ .path = "tmp" ++ std.fs.path.sep_str ++ "a.txt", .is_directory = false, .size = 2 },
        .{ .path = "tmpfile", .is_directory = false, .size = 2 },
    };
    const found = try failure_report.temp_dir_entries(arena.allocator(), &entries);
    try expectEqual(@as(usize, 1), found.len);
    try expectEqualStrings("a.txt", found[0].path);
}

//
// Builds a failed job for the report.
//
fn failed_job(label: []const u8) lane_scheduler.Job {
    return .{
        .label = label,
        .test_name = label,
        .timeout_ms = 60_000,
        .state = .finished,
        .outcome = .failed,
        .exit_status = .{ .exited = 1 },
        .duration_ms = 2000,
    };
}

//
// A failed test's details give its working directory, its temporary directory's contents, its
// output.log and every other log it wrote.
//
test "write_job_failure for a test" {
    //
    // The test makes a symbolic link, which Windows allows only with extra rights.
    //
    if (builtin.os.tag == .windows) {
        return error.SkipZigTest;
    }
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try make_test_directory(tmp.dir, false);
    const path = try location_tests.absolute_path_of(allocator, &tmp);
    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();

    const job = failed_job("login");
    try failure_report.write_job_failure(io, allocator, std.testing.allocator, &output.writer, &.{
        .job = &job,
        .working_dir = path,
        .log_path = try std.fs.path.join(allocator, &.{ path, "output.log" }),
        .test_dir = path,
        .start_failure = null,
    });
    const expected = try std.fmt.allocPrint(allocator,
        \\
        \\===== FAILED    login (exit 1, 2.0s)
        \\Working directory: {0s}
        \\Temporary directory: {0s}/tmp
        \\    dangling
        \\    data.json (2 bytes)
        \\    sub/
        \\    sub/worker.log (15 bytes)
        \\----- {0s}/output.log
        \\the test failed
        \\----- {0s}/server.log
        \\listening
        \\----- {0s}/tmp/sub/worker.log
        \\worker started
        \\
    , .{path});
    try expectEqualStrings(expected, output.written());
}

//
// A job that could not start gets the reason in place of its log, and setup.sh and teardown.sh
// get no listing.
//
test "write_job_failure for a script that could not start" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();

    var job = failed_job("setup");
    job.exit_status = null;
    try failure_report.write_job_failure(
        io,
        arena.allocator(),
        std.testing.allocator,
        &output.writer,
        &.{
            .job = &job,
            .working_dir = "/suite",
            .log_path = "/runs/a/setup.log",
            .test_dir = null,
            .start_failure = "smk found no bash.\n",
        },
    );
    try expectEqualStrings(
        "\n===== FAILED    setup (could not start, 2.0s)\n" ++
            "Working directory: /suite\n" ++
            "smk found no bash.\n",
        output.written(),
    );
}

//
// A test that leaves more logs than extra_logs_max gets the first of them printed and the rest
// counted.
//
test "write_job_failure counts the logs it leaves out" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try write_file(tmp.dir, "output.log", "");
    var log_index: usize = 0;
    while (log_index < failure_report.extra_logs_max + 2) : (log_index += 1) {
        const name = try std.fmt.allocPrint(allocator, "tmp/{d:0>3}.log", .{log_index});
        try write_file(tmp.dir, name, "x\n");
    }
    const path = try location_tests.absolute_path_of(allocator, &tmp);
    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();

    const job = failed_job("chatty");
    try failure_report.write_job_failure(io, allocator, std.testing.allocator, &output.writer, &.{
        .job = &job,
        .working_dir = path,
        .log_path = try std.fs.path.join(allocator, &.{ path, "output.log" }),
        .test_dir = path,
        .start_failure = null,
    });
    const written = output.written();
    const sep = std.fs.path.sep_str;
    try expect(std.mem.indexOf(u8, written, sep ++ "tmp" ++ sep ++ "019.log\nx\n") != null);
    try expect(std.mem.indexOf(u8, written, sep ++ "tmp" ++ sep ++ "020.log\nx\n") == null);
    try expect(std.mem.endsWith(u8, written, "... and 2 more logs in the test's directory.\n"));
}
