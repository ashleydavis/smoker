//
// Names a run and lays out its directory: `smk-<run id>/setup/` for what setup.sh builds and
// `smk-<run id>/tests/<test>/` for each copy of each test, so every test gets a directory no other
// test or run uses.
//

const std = @import("std");
const builtin = @import("builtin");

const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Io = std.Io;

//
// The length of a run id: `YYYYMMDD-HHMMSS-xxxx`.
//
pub const run_id_length = 20;

//
// A run's directories.
//
pub const TestRunnerDirectory = struct {
    //
    // `smk-<run id>`, holding everything below.
    //
    root: []const u8,
    //
    // What setup.sh builds and the tests read: SMK_RUN_DIR.
    //
    setup_dir: []const u8,
    //
    // The directory holding one directory per copy of each test.
    //
    tests_dir: []const u8,
};

//
// Writes a run id for `epoch_seconds` (UTC) and `suffix` into `buffer` and returns it.
//
// The time makes ids sort in the order runs started, and the random suffix keeps two runs started
// in the same second apart. Only lowercase letters, digits and hyphens are used, so the id fits in
// the names of cloud resources, containers and files.
//
pub fn format_run_id(buffer: *[run_id_length]u8, epoch_seconds: u64, suffix: u16) []const u8 {
    const epoch: std.time.epoch.EpochSeconds = .{
        .secs = epoch_seconds,
    };
    const year_day = epoch.getEpochDay().calculateYearDay();
    const month_day = year_day.calculateMonthDay();
    const day_seconds = epoch.getDaySeconds();

    const format = "{d:0>4}{d:0>2}{d:0>2}-{d:0>2}{d:0>2}{d:0>2}-{x:0>4}";
    const written = std.fmt.bufPrint(buffer, format, .{
        year_day.year,
        month_day.month.numeric(),
        month_day.day_index + 1,
        day_seconds.getHoursIntoDay(),
        day_seconds.getMinutesIntoHour(),
        day_seconds.getSecondsIntoMinute(),
        suffix,
    }) catch unreachable;
    assert(written.len == run_id_length);
    return written;
}

//
// Writes a run id for the current time and a random suffix into `buffer`.
//
pub fn make_run_id(io: Io, buffer: *[run_id_length]u8) []const u8 {
    const now = Io.Timestamp.now(io, .real);
    const epoch_seconds: u64 = @intCast(@divFloor(now.nanoseconds, std.time.ns_per_s));
    var random_bytes: [2]u8 = undefined;
    io.random(&random_bytes);
    return format_run_id(buffer, epoch_seconds, std.mem.readInt(u16, &random_bytes, .little));
}

//
// Returns the directory runs are made in: the first of `temp_variables` that is set, otherwise
// /tmp. A relative one is taken from `working_path`, smk's working directory. Allocates from
// `arena`.
//
pub fn temp_root(
    arena: Allocator,
    environment: *const std.process.Environ.Map,
    working_path: []const u8,
) ![]const u8 {
    assert(std.fs.path.isAbsolute(working_path));
    for (temp_variables) |name| {
        if (environment.get(name)) |tmp_dir| {
            if (tmp_dir.len > 0) {
                return std.fs.path.resolve(arena, &.{ working_path, tmp_dir });
            }
        }
    }
    if (builtin.os.tag == .windows) {
        return TempRootError.NoTempDirectory;
    }
    return "/tmp";
}

//
// The variables that name the directory for temporary files: TMPDIR, and on Windows, which has no
// /tmp, TEMP and TMP, which Windows sets for every user.
//
const temp_variables: []const []const u8 = switch (builtin.os.tag) {
    .windows => &.{ "TMPDIR", "TEMP", "TMP" },
    else => &.{"TMPDIR"},
};

//
// The error temp_root returns on Windows when no variable names a directory for temporary files.
//
pub const TempRootError = error{NoTempDirectory};

//
// Makes a test runner directory no other run has under `root_parent`, writing its run id into
// `run_id_buffer`. Two runs started in the same second can draw the same id, so an id whose
// directory exists already is drawn again. Allocates the paths from `arena`.
//
pub fn create_unique_test_runner_directory(
    io: Io,
    arena: Allocator,
    root_parent: []const u8,
    run_id_buffer: *[run_id_length]u8,
) !TestRunnerDirectory {
    var directories: ?TestRunnerDirectory = null;
    while (directories == null) {
        const run_id = make_run_id(io, run_id_buffer);
        directories = try create_test_runner_directory(io, arena, root_parent, run_id);
    }
    return directories.?;
}

//
// Makes `smk-<run_id>` under `root_parent` with its setup and tests directories, or returns null
// when a directory of that name exists already, as another run's. Allocates the paths from
// `arena`.
//
pub fn create_test_runner_directory(
    io: Io,
    arena: Allocator,
    root_parent: []const u8,
    run_id: []const u8,
) !?TestRunnerDirectory {
    assert(std.fs.path.isAbsolute(root_parent));
    assert(run_id.len > 0);

    const root_name = try std.fmt.allocPrint(arena, "smk-{s}", .{run_id});
    const root = try std.fs.path.join(arena, &.{ root_parent, root_name });
    const setup_dir = try std.fs.path.join(arena, &.{ root, "setup" });
    const tests_dir = try std.fs.path.join(arena, &.{ root, "tests" });
    //
    // Made on its own, which fails when the directory exists, so two runs never share one.
    //
    if (!try is_directory_made(create_with_parent(io, root_parent, root))) {
        return null;
    }
    try Io.Dir.cwd().createDirPath(io, setup_dir);
    try Io.Dir.cwd().createDirPath(io, tests_dir);
    return .{
        .root = root,
        .setup_dir = setup_dir,
        .tests_dir = tests_dir,
    };
}

//
// Makes the directory `path` in `parent`, making `parent` first when it is missing. TMPDIR can
// name a directory not made yet, or a link to one, which is used as it is.
//
fn create_with_parent(io: Io, parent: []const u8, path: []const u8) Io.Dir.CreateDirPathError!void {
    Io.Dir.cwd().createDir(io, path, .default_dir) catch |err| {
        if (err != error.FileNotFound) {
            return err;
        }
        try Io.Dir.cwd().createDirPath(io, parent);
        return Io.Dir.cwd().createDir(io, path, .default_dir);
    };
}

//
// Turns the result of making a directory into whether it was made: false when it exists already,
// and any other failure passed up.
//
pub fn is_directory_made(result: Io.Dir.CreateDirPathError!void) Io.Dir.CreateDirPathError!bool {
    result catch |err| {
        if (err == error.PathAlreadyExists) {
            return false;
        }
        return err;
    };
    return true;
}

//
// Returns the directory name for copy `copy` of `test_name`: the test name alone when the run
// starts one copy, `<name>-copy-<n>` when `--repeat` starts several.
//
pub fn test_directory_name(
    arena: Allocator,
    test_name: []const u8,
    copy: u32,
    repeat: u32,
) Allocator.Error![]const u8 {
    assert(copy >= 1);
    assert(copy <= repeat);
    if (repeat == 1) {
        return test_name;
    }
    return std.fmt.allocPrint(arena, "{s}-copy-{d}", .{ test_name, copy });
}

//
// Makes the directory for one copy of a test under the run's tests directory, with the `tmp`
// directory TMPDIR points at, and returns its path.
//
pub fn create_test_directory(
    io: Io,
    arena: Allocator,
    test_runner_directory: *const TestRunnerDirectory,
    directory_name: []const u8,
) ![]const u8 {
    assert(directory_name.len > 0);
    const tests_dir = test_runner_directory.tests_dir;
    const test_dir = try std.fs.path.join(arena, &.{ tests_dir, directory_name });
    const tmp_dir = try std.fs.path.join(arena, &.{ test_dir, "tmp" });
    try Io.Dir.cwd().createDirPath(io, tmp_dir);
    return test_dir;
}

//
// Deletes the directory at the absolute `path` and everything in it, and returns the error that
// stopped it, or null when it is gone. A test can leave directories it may not write, such as a
// Go module cache, so when the first attempt fails every directory in the tree is made writable
// and the delete is tried again.
//
pub fn delete_directory(io: Io, path: []const u8) ?anyerror {
    assert(std.fs.path.isAbsolute(path));
    Io.Dir.cwd().deleteTree(io, path) catch {
        return error_of(unlock_and_delete(io, path));
    };
    return null;
}

//
// Makes every directory in the tree at `path` writable, then deletes the tree.
//
fn unlock_and_delete(io: Io, path: []const u8) !void {
    try unlock_directory(io, Io.Dir.cwd(), path);
    try Io.Dir.cwd().deleteTree(io, path);
}

//
// The permissions unlock_directory gives a directory: full access for smk's user, and on Windows
// no read-only attribute.
//
const unlocked_permissions: Io.File.Permissions = switch (builtin.os.tag) {
    .windows => .default_dir,
    else => .fromMode(0o700),
};

//
// Gives smk's user full access to the directory `name` in `parent` and to every directory under
// it. A directory's own permissions are set before it is opened, so one smk may not read is
// opened too. A directory smk cannot change or open, such as one of another user's, is passed
// over, so the rest are still unlocked and the delete that follows decides.
//
fn unlock_directory(io: Io, parent: Io.Dir, name: []const u8) !void {
    parent.setFilePermissions(io, name, unlocked_permissions, .{}) catch {};
    var directory = parent.openDir(io, name, .{ .iterate = true }) catch return;
    defer directory.close(io);
    var iterator = directory.iterate();
    while (try iterator.next(io)) |entry| {
        if (entry.kind == .directory) {
            try unlock_directory(io, directory, entry.name);
        }
    }
}

//
// Returns the error `result` holds, or null when it holds none.
//
pub fn error_of(result: anyerror!void) ?anyerror {
    result catch |err| {
        return err;
    };
    return null;
}

test {
    _ = @import("test-runner-directory.test.zig");
}
