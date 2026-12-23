//
// Finds the suite directory a run uses, so `smk` works from anywhere inside a project and
// `--suite DIR` picks a second suite such as `smoke-tests-live/`.
//

const std = @import("std");

const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Io = std.Io;

//
// The directory name smk searches for when the command line names no suite.
//
pub const suite_directory_name = "smoke-tests";

//
// The file that marks a directory as a suite and holds its settings.
//
pub const config_file_name = "smoke.toml";

//
// The most parent directories the search climbs. Real paths are far shallower; the bound keeps
// the loop finite on a path that never reaches a root.
//
const search_depth_max: u32 = 4096;

//
// What locate_suite found: the suite's absolute path, or a sentence saying where it looked.
//
pub const Location = union(enum) {
    //
    // The suite directory, absolute.
    //
    path: []const u8,
    //
    // Where smk looked and what to do next, for the person who ran it.
    //
    problem: []const u8,
};

//
// Finds the suite directory.
//
// With `suite_path` from `--suite`, resolves it against `working_path` and checks it holds
// smoke.toml. Without it, checks `working_path` and every directory above it for
// `smoke-tests/smoke.toml` and takes the nearest. Allocates from `arena`.
//
pub fn locate_suite(
    io: Io,
    arena: Allocator,
    working_path: []const u8,
    suite_path: ?[]const u8,
) !Location {
    assert(std.fs.path.isAbsolute(working_path));

    if (suite_path) |given_path| {
        assert(given_path.len > 0);
        const resolved = try std.fs.path.resolve(arena, &.{ working_path, given_path });
        const config_path = try std.fs.path.join(arena, &.{ resolved, config_file_name });
        if (try is_file_present(io, config_path)) {
            return .{ .path = resolved };
        }
        return .{ .problem = try std.fmt.allocPrint(
            arena,
            "There is no {s} in {s}. A suite directory holds a {s}.",
            .{ config_file_name, resolved, config_file_name },
        ) };
    }

    var directory: []const u8 = working_path;
    var depth: u32 = 0;
    while (depth < search_depth_max) : (depth += 1) {
        const candidate = try std.fs.path.join(arena, &.{ directory, suite_directory_name });
        const config_path = try std.fs.path.join(arena, &.{ candidate, config_file_name });
        if (try is_file_present(io, config_path)) {
            return .{ .path = candidate };
        }
        directory = std.fs.path.dirname(directory) orelse break;
    }
    return .{ .problem = try std.fmt.allocPrint(
        arena,
        "smk found no {s}/{s} in {s} or any directory above it. " ++
            "Run smk inside a project, or name the suite directory with --suite.",
        .{ suite_directory_name, config_file_name, working_path },
    ) };
}

//
// Reports whether a file exists at the absolute `path`. A missing file or directory is a no; any
// other failure, such as a permission error, is passed up because the answer is unknown.
//
pub fn is_file_present(io: Io, path: []const u8) !bool {
    assert(std.fs.path.isAbsolute(path));
    Io.Dir.accessAbsolute(io, path, .{}) catch |err| switch (err) {
        error.FileNotFound => return false,
        else => return err,
    };
    return true;
}

test {
    _ = @import("suite-location.test.zig");
}
