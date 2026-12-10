//
// Tests process-scan.zig: the matching and /proc parsing on their own, the /proc scan on a
// made-up /proc in a temporary directory, and the scans and kills on real child processes.
//

const std = @import("std");
const builtin = @import("builtin");
const process_scan = @import("process-scan.zig");
const location_tests = @import("../config/suite-location.test.zig");

const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualSlices = std.testing.expectEqualSlices;
const expectEqualStrings = std.testing.expectEqualStrings;
const expectError = std.testing.expectError;
const io = std.testing.io;
const posix = std.posix;

//
// An entry matches only in full, anywhere in the block, even after an empty string.
//
test "has_entry" {
    const block = "PATH=/bin\x00SMK_TEST_DIR=/runs/a\x00\x00SMK_TEST_DIR=/runs/b\x00";
    try expect(process_scan.has_entry(block, "SMK_TEST_DIR=/runs/a"));
    try expect(process_scan.has_entry(block, "SMK_TEST_DIR=/runs/b"));
    try expect(!process_scan.has_entry(block, "SMK_TEST_DIR=/runs"));
    try expect(!process_scan.has_entry("A=1", "A=2"));
}

//
// Only digits, up to the length of the largest pid, name a process.
//
test "is_process_id" {
    try expect(process_scan.is_process_id("1"));
    try expect(process_scan.is_process_id("123456789"));
    try expect(!process_scan.is_process_id(""));
    try expect(!process_scan.is_process_id("1234567890"));
    try expect(!process_scan.is_process_id("self"));
    try expect(!process_scan.is_process_id("12a"));
}

//
// The state, parent and group are read after the name, which can hold spaces and parentheses.
//
test "parse_proc_stat reads the fields after the name" {
    const plain = try process_scan.parse_proc_stat("12 (bash) S 1 12 12 0 -1\n");
    try expectEqual(@as(u8, 'S'), plain.state);
    try expectEqual(@as(posix.pid_t, 1), plain.parent);
    try expectEqual(@as(posix.pid_t, 12), plain.group);

    const odd_name = try process_scan.parse_proc_stat("13 (a) (b c) Z 4 5 6");
    try expectEqual(@as(u8, 'Z'), odd_name.state);
    try expectEqual(@as(posix.pid_t, 4), odd_name.parent);
    try expectEqual(@as(posix.pid_t, 5), odd_name.group);
}

//
// A line without a name, with fields missing, or with fields that are not what /proc gives, is
// refused.
//
test "parse_proc_stat refuses a malformed line" {
    const malformed = process_scan.ParseError.MalformedProcStat;
    try expectError(malformed, process_scan.parse_proc_stat("12 bash S 1 12"));
    try expectError(malformed, process_scan.parse_proc_stat("12 (bash)"));
    try expectError(malformed, process_scan.parse_proc_stat("12 (bash) S"));
    try expectError(malformed, process_scan.parse_proc_stat("12 (bash) S 1"));
    try expectError(malformed, process_scan.parse_proc_stat("12 (bash) SS 1 12"));
    try expectError(malformed, process_scan.parse_proc_stat("12 (bash) S x 12"));
    try expectError(malformed, process_scan.parse_proc_stat("12 (bash) S 1 y"));
}

//
// Zombies and processes being removed are not alive; every other state is.
//
test "is_live_state" {
    try expect(process_scan.is_live_state('R'));
    try expect(process_scan.is_live_state('S'));
    try expect(process_scan.is_live_state('D'));
    try expect(!process_scan.is_live_state('Z'));
    try expect(!process_scan.is_live_state('X'));
    try expect(!process_scan.is_live_state('x'));
}

//
// Each kind of query reads the file it needs and matches only live processes.
//
test "is_proc_match" {
    try expect(try process_scan.is_proc_match(.{ .tag = "A=1" }, "A=1\x00"));
    try expect(!try process_scan.is_proc_match(.{ .tag = "A=1" }, "A=2\x00"));

    try expect(try process_scan.is_proc_match(.{ .group = 7 }, "9 (x) S 1 7"));
    try expect(!try process_scan.is_proc_match(.{ .group = 7 }, "9 (x) Z 1 7"));
    try expect(!try process_scan.is_proc_match(.{ .group = 7 }, "9 (x) S 1 8"));

    const children: process_scan.Query = .{ .children_of = 3 };
    try expect(try process_scan.is_proc_match(children, "9 (x) R 3 9"));
    try expect(!try process_scan.is_proc_match(children, "9 (x) Z 3 9"));
    try expect(!try process_scan.is_proc_match(children, "9 (x) R 4 9"));
}

//
// Writes `contents` to `path` under `dir`, making its directory.
//
fn write_file(dir: std.Io.Dir, path: []const u8, contents: []const u8) !void {
    try location_tests.write_empty_file(dir, path);
    try dir.writeFile(io, .{
        .sub_path = path,
        .data = contents,
    });
}

//
// Scans the made-up /proc at `root` for `query`, as if smk were process 20, and checks the pids
// found.
//
fn expect_scan(root: []const u8, query: process_scan.Query, expected: []const posix.pid_t) !void {
    var found: std.ArrayList(posix.pid_t) = .empty;
    defer found.deinit(std.testing.allocator);
    try process_scan.scan_proc_directory(io, std.testing.allocator, root, query, 20, &found);
    std.mem.sort(posix.pid_t, found.items, {}, std.sort.asc(posix.pid_t));
    try expectEqualSlices(posix.pid_t, expected, found.items);
}

//
// The scan finds matching processes and passes over entries that are not processes, smk's own
// pid, ended processes and another user's processes.
//
test "scan_proc_directory finds matching processes" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try write_file(tmp.dir, "12/environ", "A=1\x00SMK_TEST_DIR=/t\x00");
    try write_file(tmp.dir, "12/stat", "12 (sleep) S 20 30 30");
    try write_file(tmp.dir, "13/environ", "SMK_TEST_DIR=/other\x00");
    try write_file(tmp.dir, "13/stat", "13 (sleep) Z 20 30 30");
    try write_file(tmp.dir, "20/environ", "SMK_TEST_DIR=/t\x00");
    try write_file(tmp.dir, "20/stat", "20 (smk) S 1 30 30");
    try write_file(tmp.dir, "self/environ", "SMK_TEST_DIR=/t\x00");
    try tmp.dir.createDirPath(io, "14");
    try write_file(tmp.dir, "15/environ", "SMK_TEST_DIR=/t\x00");
    try tmp.dir.setFilePermissions(io, "15/environ", .fromMode(0o000), .{});

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const root = try location_tests.absolute_path_of(arena.allocator(), &tmp);

    try expect_scan(root, .{ .tag = "SMK_TEST_DIR=/t" }, &.{12});
    try expect_scan(root, .{ .group = 30 }, &.{12});
    try expect_scan(root, .{ .children_of = 20 }, &.{12});
}

//
// Scans a made-up /proc whose process 12 has the `environ` set up by `make_environ`.
//
fn scan_broken_environ(make_environ: *const fn (dir: std.Io.Dir) anyerror!void) !void {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "12");
    try make_environ(tmp.dir);

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const root = try location_tests.absolute_path_of(arena.allocator(), &tmp);
    try expect_scan(root, .{ .tag = "SMK_TEST_DIR=/t" }, &.{});
}

//
// Makes `environ` a symbolic link to itself, which cannot be opened.
//
fn make_looping_environ(dir: std.Io.Dir) anyerror!void {
    try dir.symLink(io, "environ", "12/environ", .{});
}

//
// Makes `environ` a directory, which opens but cannot be read.
//
fn make_directory_environ(dir: std.Io.Dir) anyerror!void {
    try dir.createDirPath(io, "12/environ");
}

//
// A failure to open or read a /proc file, other than for an ended process or another user's
// process, is passed up.
//
test "scan_proc_directory passes up other failures" {
    try expectError(error.ProcOpenFailed, scan_broken_environ(make_looping_environ));
    try expectError(error.ProcReadFailed, scan_broken_environ(make_directory_environ));
}

//
// Starts `/bin/sh -c "echo started; exec sleep 300"` with SMK_TEST_DIR set, in a process group of
// its own, and waits until the shell has started, so its environment is the one it was given.
//
fn start_sleeper(environment: *std.process.Environ.Map) !std.process.Child {
    try environment.put("SMK_TEST_DIR", "/smk-process-scan-unit-test");
    var child = try std.process.spawn(io, .{
        .argv = &.{ "/bin/sh", "-c", "echo started; exec sleep 300" },
        .environ_map = environment,
        .stdin = .ignore,
        .stdout = .pipe,
        .stderr = .ignore,
        .pgid = 0,
    });
    var started: [8]u8 = undefined;
    var stdout_buffer: [64]u8 = undefined;
    var stdout_reader = child.stdout.?.reader(io, &stdout_buffer);
    try stdout_reader.interface.readSliceAll(&started);
    try expectEqualStrings("started\n", &started);
    return child;
}

//
// A real child is found by its tag and its group, killed by its tag, and once reaped found by
// neither.
//
test "kill_matching_processes kills a tagged process" {
    var environment = std.process.Environ.Map.init(std.testing.allocator);
    defer environment.deinit();
    var child = try start_sleeper(&environment);
    const tag: process_scan.Query = .{ .tag = "SMK_TEST_DIR=/smk-process-scan-unit-test" };
    const group: process_scan.Query = .{ .group = child.id.? };

    try expect(try process_scan.is_any_matching(io, std.testing.allocator, group));
    const killed = try process_scan.kill_matching_processes(io, std.testing.allocator, tag);
    try expect(killed.is_any_found);
    const term = try child.wait(io);
    try expectEqual(std.process.Child.Term{ .signal = .KILL }, term);

    try expect(!try process_scan.is_any_matching(io, std.testing.allocator, group));
    const none = try process_scan.kill_matching_processes(io, std.testing.allocator, tag);
    try expect(!none.is_any_found);
    try expect(!none.is_any_left);
}

//
// EPERM from signal 0 can mean a live process of another user, so it counts as alive.
//
test "group_exists_result" {
    try expect(try process_scan.group_exists_result(.SUCCESS));
    try expect(!try process_scan.group_exists_result(.SRCH));
    try expect(try process_scan.group_exists_result(.PERM));
    try expectError(error.SignalRefused, process_scan.group_exists_result(.INVAL));
}

//
// Becoming a subreaper works where smk runs.
//
test "become_subreaper" {
    try process_scan.become_subreaper();
}

//
// A read that failed because the process ended gives null; any other failure is an error.
//
test "read_failure_result" {
    try expectEqual(@as(?[]u8, null), try process_scan.read_failure_result(.SRCH));
    try expectError(error.ProcReadFailed, process_scan.read_failure_result(.ISDIR));
}

//
// An open that failed because the process ended or is another user's gives null; any other
// failure is an error.
//
test "open_failure_result" {
    try expectEqual(@as(?[]u8, null), try process_scan.open_failure_result(.NOENT));
    try expectEqual(@as(?[]u8, null), try process_scan.open_failure_result(.SRCH));
    try expectEqual(@as(?[]u8, null), try process_scan.open_failure_result(.ACCES));
    try expectEqual(@as(?[]u8, null), try process_scan.open_failure_result(.PERM));
    try expectError(error.ProcOpenFailed, process_scan.open_failure_result(.LOOP));
}

//
// smk's children are read from every thread's `children` file, and entries that are not threads
// are passed over.
//
test "list_own_children reads every thread's children" {
    //
    // macOS has no `children` files, so smk never reads them there.
    //
    if (builtin.os.tag != .linux) {
        return error.SkipZigTest;
    }
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "self/task/1");
    try tmp.dir.createDirPath(io, "self/task/2");
    try tmp.dir.createDirPath(io, "self/task/other");
    try tmp.dir.writeFile(io, .{ .sub_path = "self/task/1/children", .data = "5 6 " });
    try tmp.dir.writeFile(io, .{ .sub_path = "self/task/2/children", .data = "7\n" });

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const root = try location_tests.absolute_path_of(arena.allocator(), &tmp);
    var found: std.ArrayList(std.posix.pid_t) = .empty;
    defer found.deinit(std.testing.allocator);
    try std.testing.expect(try process_scan.list_own_children(
        io,
        std.testing.allocator,
        root,
        &found,
    ));
    std.mem.sort(std.posix.pid_t, found.items, {}, std.sort.asc(std.posix.pid_t));
    try std.testing.expectEqualSlices(std.posix.pid_t, &.{ 5, 6, 7 }, found.items);
}

//
// Without a thread's `children` file, or without the threads at all, smk cannot tell its
// children, and says so.
//
test "list_own_children without the files" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const root = try location_tests.absolute_path_of(arena.allocator(), &tmp);
    var found: std.ArrayList(std.posix.pid_t) = .empty;
    defer found.deinit(std.testing.allocator);

    try std.testing.expect(!try process_scan.list_own_children(
        io,
        std.testing.allocator,
        root,
        &found,
    ));
    try tmp.dir.createDirPath(io, "self/task/1");
    try std.testing.expect(!try process_scan.list_own_children(
        io,
        std.testing.allocator,
        root,
        &found,
    ));
    try std.testing.expectEqual(@as(usize, 0), found.items.len);
}

//
// The real `children` files of the test process can be read.
//
test "list_own_children reads /proc" {
    //
    // macOS has no `children` files, so smk never reads them there.
    //
    if (builtin.os.tag != .linux) {
        return error.SkipZigTest;
    }
    var found: std.ArrayList(std.posix.pid_t) = .empty;
    defer found.deinit(std.testing.allocator);
    try std.testing.expect(try process_scan.list_own_children(
        io,
        std.testing.allocator,
        "/proc",
        &found,
    ));
}
