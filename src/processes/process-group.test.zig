//
// Tests the PATH search in process-group.zig with directories in a temporary directory. Starting,
// reaping and signalling processes reach outside the test process, so smk's smoke tests cover
// them instead.
//

const std = @import("std");
const builtin = @import("builtin");
const process_group = @import("process-group.zig");
const location_tests = @import("../config/suite-location.test.zig");

const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;
const io = std.testing.io;

//
// The first directory on PATH that holds an executable file of the name wins; missing
// directories, a file in the PATH, a directory smk may not search, a file smk may not run and a
// directory of the name are passed over.
//
test "find_executable searches PATH in order" {
    //
    // The test sets permission bits and runs a PATH of POSIX paths, neither of which Windows has.
    //
    if (builtin.os.tag == .windows) {
        return error.SkipZigTest;
    }
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try location_tests.write_empty_file(tmp.dir, "first/tool");
    try tmp.dir.setFilePermissions(io, "first/tool", .fromMode(0o755), .{});
    try location_tests.write_empty_file(tmp.dir, "second/tool");
    try tmp.dir.setFilePermissions(io, "second/tool", .fromMode(0o755), .{});
    try location_tests.write_empty_file(tmp.dir, "plain/tool");
    try tmp.dir.createDirPath(io, "folder/tool");
    try location_tests.write_empty_file(tmp.dir, "a-file");
    try location_tests.write_empty_file(tmp.dir, "locked/tool");
    try tmp.dir.setFilePermissions(io, "locked", .fromMode(0o000), .{});
    defer tmp.dir.setFilePermissions(io, "locked", .fromMode(0o755), .{}) catch |err| {
        std.debug.panic("could not unlock the test directory: {s}", .{@errorName(err)});
    };

    const root = try location_tests.absolute_path_of(arena.allocator(), &tmp);
    const search_path = try std.fmt.allocPrint(
        arena.allocator(),
        "{s}/missing:{s}/a-file:{s}/locked:{s}/plain:{s}/folder:{s}/first:{s}/second",
        .{ root, root, root, root, root, root, root },
    );
    var environment = std.process.Environ.Map.init(std.testing.allocator);
    defer environment.deinit();
    try environment.put("PATH", search_path);

    const found = try process_group.find_executable(
        io,
        arena.allocator(),
        &environment,
        root,
        "tool",
    );
    const expected = try std.fmt.allocPrint(arena.allocator(), "{s}/first/tool", .{root});
    try expectEqualStrings(expected, found.?);

    //
    // A relative entry is taken from the working directory, and an empty one is the working
    // directory itself.
    //
    try environment.put("PATH", "missing:second");
    const relative = try process_group.find_executable(
        io,
        arena.allocator(),
        &environment,
        root,
        "tool",
    );
    const expected_relative = try std.fmt.allocPrint(
        arena.allocator(),
        "{s}/second/tool",
        .{root},
    );
    try expectEqualStrings(expected_relative, relative.?);

    const first_dir = try std.fmt.allocPrint(arena.allocator(), "{s}/first", .{root});
    try environment.put("PATH", ":missing");
    const empty = try process_group.find_executable(
        io,
        arena.allocator(),
        &environment,
        first_dir,
        "tool",
    );
    try expectEqualStrings(expected, empty.?);
}

//
// A name on no PATH directory, and an environment with no PATH, give null.
//
test "find_executable gives null when nothing matches" {
    //
    // The test runs a PATH of POSIX paths, which Windows does not have.
    //
    if (builtin.os.tag == .windows) {
        return error.SkipZigTest;
    }
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var environment = std.process.Environ.Map.init(std.testing.allocator);
    defer environment.deinit();

    const without_path = try process_group.find_executable(
        io,
        arena.allocator(),
        &environment,
        "/",
        "x",
    );
    try expectEqual(@as(?[]const u8, null), without_path);

    try environment.put("PATH", "/nonexistent-smk-directory");
    const not_found = try process_group.find_executable(
        io,
        arena.allocator(),
        &environment,
        "/",
        "x",
    );
    try expectEqual(@as(?[]const u8, null), not_found);
}

//
// A PATH entry smk cannot look in for any reason, here one too long for a path, is passed over.
//
test "find_executable passes over an entry it cannot look in" {
    //
    // The test locks a directory with permission bits, which Windows does not have.
    //
    if (builtin.os.tag == .windows) {
        return error.SkipZigTest;
    }
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var environment = std.process.Environ.Map.init(std.testing.allocator);
    defer environment.deinit();

    const long_directory = try arena.allocator().alloc(u8, std.fs.max_path_bytes + 10);
    @memset(long_directory, 'd');
    long_directory[0] = '/';
    try environment.put("PATH", long_directory);
    const result = try process_group.find_executable(
        io,
        arena.allocator(),
        &environment,
        "/",
        "bash",
    );
    try expectEqual(@as(?[]const u8, null), result);
}

//
// A signal a live process took is true, one with no live process to take it is false, and any
// other refusal is an error.
//
test "signal_result" {
    //
    // Signals and errno codes are POSIX only.
    //
    if (builtin.os.tag == .windows) {
        return error.SkipZigTest;
    }
    try expect(try process_group.signal_result(.SUCCESS));
    try expect(!try process_group.signal_result(.SRCH));
    try expect(!try process_group.signal_result(.PERM));
    try std.testing.expectError(error.SignalRefused, process_group.signal_result(.INVAL));
}

//
// Only success passes a system call that must work.
//
test "check_result" {
    //
    // errno codes are POSIX only.
    //
    if (builtin.os.tag == .windows) {
        return error.SkipZigTest;
    }
    try process_group.check_result(.SUCCESS);
    try std.testing.expectError(error.SystemCallFailed, process_group.check_result(.INVAL));
}

//
// A waitpid that reaped nothing is fine with no error or no children, and fails otherwise.
//
test "check_wait_result" {
    //
    // waitpid is POSIX only.
    //
    if (builtin.os.tag == .windows) {
        return error.SkipZigTest;
    }
    try process_group.check_wait_result(.SUCCESS);
    try process_group.check_wait_result(.CHILD);
    try std.testing.expectError(error.SystemCallFailed, process_group.check_wait_result(.INVAL));
}

//
// Output waiting in the pipe is copied up to the read limit in one call, and the rest by the
// next, which stops when the pipe is empty; closing the pipe's write end ends the output.
//
test "copy_waiting_output copies up to the read limit" {
    //
    // The test makes a POSIX pipe.
    //
    if (builtin.os.tag == .windows) {
        return error.SkipZigTest;
    }
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const pipe_ends = try std.Io.Threaded.pipe2(.{
        .CLOEXEC = true,
    });
    var process: process_group.RunningProcess = .{
        .pid = 1,
        .output = .{
            .handle = pipe_ends[0],
            .flags = .{
                .nonblocking = false,
            },
        },
        .log_file = try tmp.dir.createFile(io, "output.log", .{}),
    };
    defer process_group.close_process(io, &process);

    const chunk = [_]u8{'x'} ** 1000;
    for (0..40) |_| {
        const written = std.c.write(pipe_ends[1], &chunk, chunk.len);
        try expectEqual(@as(isize, chunk.len), written);
    }
    try process_group.copy_waiting_output(io, &process, 1);
    try expectEqual(@as(u64, 1), process.read_count);
    try process_group.copy_waiting_output(io, &process, 16);
    try expect(process.read_count >= 2);
    try expect(!process.is_output_ended);

    _ = std.c.close(pipe_ends[1]);
    try process_group.copy_waiting_output(io, &process, 16);
    try expect(process.is_output_ended);
    var buffer: [64 * 1024]u8 = undefined;
    const logged = try tmp.dir.readFile(io, "output.log", &buffer);
    try expectEqual(@as(usize, 40 * chunk.len), logged.len);
}

//
// A limit that is enough stays as it is; a lower one rises to what the lanes need, up to the
// hard limit.
//
test "wanted_open_files" {
    //
    // Windows has no limit on open files to raise.
    //
    if (builtin.os.tag == .windows) {
        return error.SkipZigTest;
    }
    try expectEqual(@as(std.posix.rlim_t, 1024), process_group.wanted_open_files(1024, 4096, 5));
    try expectEqual(@as(std.posix.rlim_t, 576), process_group.wanted_open_files(256, 4096, 256));
    try expectEqual(@as(std.posix.rlim_t, 300), process_group.wanted_open_files(256, 300, 256));
}

//
// Raising the limit works where smk runs.
//
test "raise_open_file_limit" {
    try process_group.raise_open_file_limit(4);
}
