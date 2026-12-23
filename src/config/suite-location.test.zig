//
// Tests suite-location.zig: builds directory trees in a temporary directory and checks the search
// upwards, `--suite`, the not-found sentences and a directory smk may not read.
//

const std = @import("std");
const builtin = @import("builtin");
const suite_location = @import("suite-location.zig");

const expect = std.testing.expect;
const expectEqualStrings = std.testing.expectEqualStrings;
const io = std.testing.io;

//
// Returns the absolute path of a temporary directory, allocated from `arena`.
//
pub fn absolute_path_of(
    arena: std.mem.Allocator,
    tmp: *std.testing.TmpDir,
) ![]const u8 {
    return tmp.dir.realPathFileAlloc(io, ".", arena);
}

//
// Writes an empty file at `sub_path` in `dir`, making its parent directories.
//
pub fn write_empty_file(dir: std.Io.Dir, sub_path: []const u8) !void {
    if (std.fs.path.dirname(sub_path)) |parent| {
        try dir.createDirPath(io, parent);
    }
    try dir.writeFile(io, .{
        .sub_path = sub_path,
        .data = "",
    });
}

//
// The nearest smoke-tests/smoke.toml wins, searching from a directory deep inside the project.
//
test "the search finds smoke-tests in a parent directory" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try write_empty_file(tmp.dir, "project/smoke-tests/smoke.toml");
    try tmp.dir.createDirPath(io, "project/src/deep");
    const root = try absolute_path_of(arena.allocator(), &tmp);
    const start = try std.fs.path.join(arena.allocator(), &.{ root, "project", "src", "deep" });

    const location = try suite_location.locate_suite(io, arena.allocator(), start, null);
    try expect(location == .path);
    const expected = try std.fs.path.join(arena.allocator(), &.{ root, "project", "smoke-tests" });
    try expectEqualStrings(expected, location.path);
}

//
// With no smoke-tests directory anywhere above, the problem names the starting directory. The
// search starts at the root directory, because the test's temporary directories are inside this
// repository, which has smk's own suite above them.
//
test "the search reports where it looked when nothing is found" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const location = try suite_location.locate_suite(io, arena.allocator(), "/", null);
    try expect(location == .problem);
    try expectEqualStrings(
        "smk found no smoke-tests/smoke.toml in / or any directory above it. " ++
            "Run smk inside a project, or name the suite directory with --suite.",
        location.problem,
    );
}

//
// `--suite` with a relative path resolves against the working directory.
//
test "a named suite resolves against the working directory" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try write_empty_file(tmp.dir, "live-tests/smoke.toml");
    const root = try absolute_path_of(arena.allocator(), &tmp);

    const location = try suite_location.locate_suite(io, arena.allocator(), root, "live-tests");
    try expect(location == .path);
    const expected = try std.fs.path.join(arena.allocator(), &.{ root, "live-tests" });
    try expectEqualStrings(expected, location.path);
}

//
// `--suite` naming a directory without smoke.toml is a problem that names the directory.
//
test "a named suite without smoke.toml is a problem" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.createDirPath(io, "empty");
    const root = try absolute_path_of(arena.allocator(), &tmp);

    const location = try suite_location.locate_suite(io, arena.allocator(), root, "empty");
    try expect(location == .problem);
    try expect(std.mem.startsWith(u8, location.problem, "There is no smoke.toml in "));
}

//
// A file inside a directory smk may not read is an error, not a missing file, because smk cannot
// know whether the file is there.
//
test "is_file_present passes up a permission error" {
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

    try write_empty_file(tmp.dir, "locked/smoke.toml");
    try tmp.dir.setFilePermissions(io, "locked", .fromMode(0o000), .{});
    defer tmp.dir.setFilePermissions(io, "locked", .fromMode(0o755), .{}) catch |err| {
        std.debug.panic("could not unlock the test directory: {s}", .{@errorName(err)});
    };

    const root = try absolute_path_of(arena.allocator(), &tmp);
    const path = try std.fs.path.join(arena.allocator(), &.{ root, "locked/smoke.toml" });
    const result = suite_location.is_file_present(io, path);
    try std.testing.expectError(error.AccessDenied, result);
}
