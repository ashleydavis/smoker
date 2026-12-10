//
// Writes the part of the report about each job that did not pass: its result, its working
// directory, what it left in its temporary directory and every log it wrote, so a failure can be
// understood from the report alone.
//

const std = @import("std");
const lane_scheduler = @import("../run/lane-scheduler.zig");
const report = @import("report.zig");

const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Io = std.Io;
const ListingEntry = report.ListingEntry;

//
// The name of the log smk writes each test's output to, in the test's directory.
//
pub const output_log_name = "output.log";

//
// The name of the directory TMPDIR points at, in each test's directory.
//
pub const temp_dir_name = "tmp";

//
// The most logs besides output.log the report prints for one test, so a test that writes a log
// per request still leaves a report that can be read.
//
pub const extra_logs_max = 20;

//
// What the report needs about one job that did not pass.
//
pub const FailedJob = struct {
    //
    // The job.
    //
    job: *const lane_scheduler.Job,
    //
    // The directory the job ran in.
    //
    working_dir: []const u8,
    //
    // The job's log.
    //
    log_path: []const u8,
    //
    // For a test, its directory, which holds its temporary directory and any other logs it wrote.
    // Null for setup.sh and teardown.sh, which run in the suite directory.
    //
    test_dir: ?[]const u8,
    //
    // Why the job could not start, when it could not, printed in place of its log.
    //
    start_failure: ?[]const u8,
    //
    // Whether the report is in colour.
    //
    style: report.Style = .plain,
};

//
// What smk found in a directory.
//
pub const Listing = struct {
    //
    // Every file and directory in it, at any depth, sorted by path.
    //
    entries: []const ListingEntry,
    //
    // The last error that kept smk from reading part of it, or null when it read all of it.
    //
    problem: ?anyerror,
};

//
// Writes the report's part about `failed`. Reads its files with `io`; the listing's paths come
// from `arena` and the walk's own memory from `gpa`, freed as the walk ends.
//
pub fn write_job_failure(
    io: Io,
    arena: Allocator,
    gpa: Allocator,
    out: *Io.Writer,
    failed: *const FailedJob,
) !void {
    try report.write_failure_heading(out, failed.job, failed.working_dir, failed.style);
    var listing: Listing = .{ .entries = &.{}, .problem = null };
    if (failed.test_dir) |test_dir| {
        listing = try list_directory(io, arena, gpa, test_dir);
        const temp_entries = try temp_dir_entries(arena, listing.entries);
        const shown_count = @min(temp_entries.len, report.listing_entries_max);
        try report.write_listing(
            out,
            try std.fs.path.join(arena, &.{ test_dir, temp_dir_name }),
            temp_entries[0..shown_count],
            temp_entries.len,
            listing.problem,
        );
    }

    if (failed.start_failure) |text| {
        try out.writeAll(text);
        return;
    }
    try write_log(io, arena, out, failed.log_path);
    if (failed.test_dir) |test_dir| {
        var log_count: usize = 0;
        for (listing.entries) |entry| {
            if (!is_extra_log(&entry)) {
                continue;
            }
            log_count += 1;
            if (log_count <= extra_logs_max) {
                try write_log(io, arena, out, try std.fs.path.join(arena, &.{
                    test_dir,
                    entry.path,
                }));
            }
        }
        if (log_count > extra_logs_max) {
            try out.print("... and {d} more logs in the test's directory.\n", .{
                log_count - extra_logs_max,
            });
        }
    }
}

//
// Reads the log at `path` and writes it to the report, or a line giving why it could not be read.
//
fn write_log(io: Io, arena: Allocator, out: *Io.Writer, path: []const u8) !void {
    const read_result = Io.Dir.cwd().readFileAlloc(io, path, arena, .unlimited);
    try report.write_log_file(out, path, try report.log_text_of(arena, read_result));
}

//
// Reports whether `entry`, from a test's directory, is a log the report prints after output.log:
// a file whose name ends in `.log`.
//
pub fn is_extra_log(entry: *const ListingEntry) bool {
    if (entry.is_directory) {
        return false;
    }
    if (std.mem.eql(u8, entry.path, output_log_name)) {
        return false;
    }
    return std.mem.endsWith(u8, entry.path, ".log");
}

//
// Returns the entries of a test's directory listing that are inside its temporary directory, with
// their paths taken from the temporary directory. Allocates from `arena`.
//
pub fn temp_dir_entries(
    arena: Allocator,
    entries: []const ListingEntry,
) Allocator.Error![]const ListingEntry {
    const prefix = temp_dir_name ++ std.fs.path.sep_str;
    var found: std.ArrayList(ListingEntry) = .empty;
    for (entries) |entry| {
        if (std.mem.startsWith(u8, entry.path, prefix)) {
            var inner = entry;
            inner.path = entry.path[prefix.len..];
            try found.append(arena, inner);
        }
    }
    return found.items;
}

//
// Lists every file and directory under `dir_path`, sorted by path. A directory smk cannot open or
// read is listed without what it holds, and the error is kept in the listing's `problem`.
//
pub fn list_directory(
    io: Io,
    arena: Allocator,
    gpa: Allocator,
    dir_path: []const u8,
) Allocator.Error!Listing {
    var dir = Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true }) catch |err| {
        return .{ .entries = &.{}, .problem = err };
    };
    defer dir.close(io);
    var walker = try dir.walkSelectively(gpa);
    defer walker.deinit();

    var entries: std.ArrayList(ListingEntry) = .empty;
    var problem: ?anyerror = null;
    //
    // The walk ends: each entry is returned once, and a directory that fails to read is dropped
    // from the walk, so every pass either returns an entry or shortens what is left.
    //
    while (walk_step(walker.next(io), &problem)) |step| {
        if (step) |entry| {
            try record_entry(io, arena, &walker, entry, &entries, &problem);
        }
    }
    std.mem.sort(ListingEntry, entries.items, {}, is_path_before);
    return .{ .entries = entries.items, .problem = problem };
}

//
// Returns what one step of a walk found: null when the walk has ended, an entry, or an empty
// optional when reading a directory failed, whose error goes in `problem` while the walk goes on.
//
pub fn walk_step(
    result: Io.Dir.SelectiveWalker.Error!?Io.Dir.Walker.Entry,
    problem: *?anyerror,
) ??Io.Dir.Walker.Entry {
    const next_entry = result catch |err| {
        problem.* = err;
        return @as(?Io.Dir.Walker.Entry, null);
    };
    const entry = next_entry orelse return null;
    return @as(?Io.Dir.Walker.Entry, entry);
}

//
// Adds `entry` to `entries`, with its size when it is a file, and makes the walk go into it when
// it is a directory. A directory smk cannot open is listed without what it holds.
//
fn record_entry(
    io: Io,
    arena: Allocator,
    walker: *Io.Dir.SelectiveWalker,
    entry: Io.Dir.Walker.Entry,
    entries: *std.ArrayList(ListingEntry),
    problem: *?anyerror,
) Allocator.Error!void {
    const is_directory = entry.kind == .directory;
    var size: ?u64 = null;
    if (is_directory) {
        walker.enter(io, entry) catch |err| {
            problem.* = err;
        };
    } else {
        size = size_of(io, entry.dir, entry.basename);
    }
    try entries.append(arena, .{
        .path = try arena.dupe(u8, entry.path),
        .is_directory = is_directory,
        .size = size,
    });
}

//
// Returns the size of the file `name` in `dir`, or null when smk cannot read it.
//
fn size_of(io: Io, dir: Io.Dir, name: []const u8) ?u64 {
    const stat = dir.statFile(io, name, .{}) catch return null;
    return stat.size;
}

//
// Orders listing entries by path, for std.mem.sort.
//
fn is_path_before(_: void, left: ListingEntry, right: ListingEntry) bool {
    return std.mem.lessThan(u8, left.path, right.path);
}

test {
    _ = @import("failure-report.test.zig");
}
