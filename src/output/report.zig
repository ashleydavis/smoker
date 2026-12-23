//
// Writes what a run prints: one line as each job ends, the details of the jobs that did not pass,
// the lists of results, the counts and the command that reruns the failures, so every run reads
// the same way.
//

const std = @import("std");
const lane_scheduler = @import("../run/lane-scheduler.zig");

const assert = std.debug.assert;
const Writer = std.Io.Writer;
const Job = lane_scheduler.Job;

//
// How smk's output looks: in colour on a terminal, plain everywhere else.
//
pub const Style = struct {
    //
    // Whether results are written with terminal colour codes.
    //
    is_color: bool,

    //
    // Output with no colour codes, for a file, a pipe or CI.
    //
    pub const plain: Style = .{ .is_color = false };
};

//
// Reports whether smk writes in colour: only to a terminal, and only when NO_COLOR, the variable
// people set to turn colour off in every program that honours it, is unset or empty.
//
pub fn is_color_wanted(is_terminal: bool, no_color: ?[]const u8) bool {
    if (!is_terminal) {
        return false;
    }
    if (no_color) |value| {
        return value.len == 0;
    }
    return true;
}

//
// The terminal colour codes smk writes, each the parameters of one `ESC [ ... m` sequence.
//
pub const color_green = "32";
pub const color_red = "1;31";
pub const color_yellow = "33";
pub const color_cyan = "36";
pub const color_bold = "1";
pub const color_list_name = "1;36";

//
// Writes `text` in the colour `color`, one of the color_ constants, when `style` uses colour, and
// as it is otherwise.
//
pub fn write_colored(
    writer: *Writer,
    style: Style,
    color: []const u8,
    text: []const u8,
) Writer.Error!void {
    try write_color_start(writer, style, color);
    try writer.writeAll(text);
    try write_color_end(writer, style);
}

//
// Starts writing in the colour `color` when `style` uses colour. write_color_end goes back to the
// terminal's own colour.
//
pub fn write_color_start(writer: *Writer, style: Style, color: []const u8) Writer.Error!void {
    if (style.is_color) {
        try writer.print("\x1b[{s}m", .{color});
    }
}

//
// Goes back to the terminal's own colour when `style` uses colour.
//
pub fn write_color_end(writer: *Writer, style: Style) Writer.Error!void {
    if (style.is_color) {
        try writer.writeAll("\x1b[0m");
    }
}

//
// Where a job's files are, for the reminder under each job that did not pass.
//
pub const JobFiles = struct {
    //
    // The directory the job ran in.
    //
    working_dir: []const u8,
    //
    // The log its output went to.
    //
    log_path: []const u8,
};

//
// The jobs of one phase, with where each one's files are, in the same order.
//
pub const PhaseResults = struct {
    jobs: []const Job,
    files: []const JobFiles,
};

//
// Writes the line for a job that has ended, such as `PASSED  version (1.2s)`.
//
// The word comes first and is padded to one width, so a column of results lines up and a failure
// stands out when the eye runs down it. On a terminal the word is in colour as well.
//
pub fn write_result_line(writer: *Writer, job: *const Job, style: Style) Writer.Error!void {
    assert(job.state == .finished);
    assert(job.outcome != .pending);
    assert(job.outcome != .not_run);
    switch (job.outcome) {
        .passed => {
            try write_colored(writer, style, color_green, "PASSED   ");
            try writer.print(" {s} (", .{job.label});
        },
        .failed => {
            try write_colored(writer, style, color_red, "FAILED   ");
            try writer.print(" {s} (", .{job.label});
            if (job.exit_status) |exit_status| {
                switch (exit_status) {
                    .exited => |code| {
                        if (code != 0) {
                            try writer.print("exit {d}, ", .{code});
                        }
                    },
                    .signaled => |signal_number| {
                        try writer.print("killed by signal {d}, ", .{signal_number});
                    },
                }
            } else {
                try writer.writeAll("could not start, ");
            }
            if (job.has_leftover) {
                try writer.writeAll("left processes running, ");
            }
        },
        .timed_out => {
            try write_colored(writer, style, color_red, "TIMED OUT");
            try writer.print(" {s} (limit {d}s, ", .{
                job.label,
                @divExact(job.timeout_ms, std.time.ms_per_s),
            });
        },
        .stopped, .pending, .not_run => {
            try write_colored(writer, style, color_yellow, "STOPPED  ");
            try writer.print(" {s} (", .{job.label});
        },
    }
    try write_duration(writer, job.duration_ms);
    try writer.writeAll(")\n");
}

//
// Writes a duration in milliseconds as seconds with one decimal place, such as `12.4s`.
//
pub fn write_duration(writer: *Writer, duration_ms: i64) Writer.Error!void {
    assert(duration_ms >= 0);
    const tenths = @divFloor(duration_ms, 100);
    try writer.print("{d}.{d}s", .{ @divFloor(tenths, 10), @mod(tenths, 10) });
}

//
// The most bytes of one log the failure report prints. A longer log is printed from the first
// line that starts in its last log_bytes_max bytes, which hold the end, where a test's failure
// usually is.
//
pub const log_bytes_max = 256 * 1024;

//
// The most entries of a temporary directory the failure report lists.
//
pub const listing_entries_max = 200;

//
// One file or directory in a failed job's temporary directory.
//
pub const ListingEntry = struct {
    //
    // Its path from the temporary directory.
    //
    path: []const u8,
    //
    // Whether it is a directory, which is listed with a slash after its name and no size.
    //
    is_directory: bool,
    //
    // Its size in bytes, or null when smk could not read it.
    //
    size: ?u64,
};

//
// Writes the heading of a failed job's part of the failure report: its result line and its
// working directory.
//
pub fn write_failure_heading(
    writer: *Writer,
    job: *const Job,
    working_dir: []const u8,
    style: Style,
) Writer.Error!void {
    assert(working_dir.len > 0);
    try writer.writeAll("\n");
    try write_colored(writer, style, color_bold, "=====");
    try writer.writeAll(" ");
    try write_result_line(writer, job, style);
    try writer.print("Working directory: {s}\n", .{working_dir});
}

//
// Writes the `smk list` entry for the test called `test_name`: its name in bold cyan, then its
// `description`, if it has one, under it with every line indented, so a description of several
// lines stays readable. Every entry but the first starts with a blank line, so the tests stand
// apart from each other.
//
pub fn write_list_entry(
    writer: *Writer,
    test_name: []const u8,
    description: ?[]const u8,
    is_first: bool,
    style: Style,
) Writer.Error!void {
    assert(test_name.len > 0);
    if (!is_first) {
        try writer.writeAll("\n");
    }
    try write_colored(writer, style, color_list_name, test_name);
    try writer.writeAll("\n");
    const text = description orelse return;
    var lines = std.mem.splitScalar(u8, std.mem.trimEnd(u8, text, "\n"), '\n');
    while (lines.next()) |line| {
        try writer.print("    {s}\n", .{line});
    }
}

//
// Writes the list of what a failed test left in its temporary directory, one entry a line, or a
// line noting it is empty. `entries` holds the first entries of the `entry_count` there are.
// `problem` names an error that kept smk from reading all of the test's directory.
//
pub fn write_listing(
    writer: *Writer,
    temp_dir: []const u8,
    entries: []const ListingEntry,
    entry_count: usize,
    problem: ?anyerror,
) Writer.Error!void {
    assert(entries.len <= entry_count);
    try writer.print("Temporary directory: {s}\n", .{temp_dir});
    if (entry_count == 0 and problem == null) {
        try writer.writeAll("    (empty)\n");
    }
    for (entries) |entry| {
        if (entry.is_directory) {
            try writer.print("    {s}/\n", .{entry.path});
        } else if (entry.size) |size| {
            try writer.print("    {s} ({d} bytes)\n", .{ entry.path, size });
        } else {
            try writer.print("    {s}\n", .{entry.path});
        }
    }
    if (entry_count > entries.len) {
        try writer.print("    ... and {d} more.\n", .{entry_count - entries.len});
    }
    if (problem) |err| {
        try writer.print("    smk could not read everything in the test's directory: {s}.\n", .{
            @errorName(err),
        });
    }
}

//
// Writes one log of a job that did not pass, under a line naming the file, so the person can read
// what went wrong without opening it. A log longer than log_bytes_max is printed from a line near
// its end, after a line giving how much was left out.
//
pub fn write_log_file(writer: *Writer, path: []const u8, log_text: []const u8) Writer.Error!void {
    assert(path.len > 0);
    try writer.print("----- {s}\n", .{path});
    if (log_text.len == 0) {
        try writer.writeAll("(empty)\n");
        return;
    }
    var text = log_text;
    if (text.len > log_bytes_max) {
        text = text[text.len - log_bytes_max ..];
        if (std.mem.indexOfScalar(u8, text, '\n')) |newline_index| {
            text = text[newline_index + 1 ..];
        }
        try writer.print("(The first {d} bytes are left out here; the file holds them.)\n", .{
            log_text.len - text.len,
        });
    }
    try writer.writeAll(text);
    if (text.len > 0 and text[text.len - 1] != '\n') {
        try writer.writeAll("\n");
    }
}

//
// Writes the result line of every job that ran, the ones that passed first and the rest after
// them, so the run ends with a list of what did not pass just above the counts. Under each job that
// did not pass go its directory and its log, so the person knows where to look without scrolling
// back to its details.
//
pub fn write_result_lists(
    writer: *Writer,
    phases: []const PhaseResults,
    style: Style,
) Writer.Error!void {
    var passed_count: usize = 0;
    var not_passed_count: usize = 0;
    for (phases) |phase| {
        assert(phase.jobs.len == phase.files.len);
        for (phase.jobs) |job| {
            if (job.outcome == .passed) {
                passed_count += 1;
            } else if (job.outcome != .not_run) {
                not_passed_count += 1;
            }
        }
    }
    if (passed_count > 0) {
        try writer.print("\nPassed ({d}):\n", .{passed_count});
        try write_result_group(writer, phases, true, style);
    }
    if (not_passed_count > 0) {
        try writer.print("\nDid not pass ({d}):\n", .{not_passed_count});
        try write_result_group(writer, phases, false, style);
    }
}

//
// Writes, indented, the result line of every job that passed, or of every job that ran and did
// not pass with its directory and log under it.
//
fn write_result_group(
    writer: *Writer,
    phases: []const PhaseResults,
    is_passed_group: bool,
    style: Style,
) Writer.Error!void {
    for (phases) |phase| {
        for (phase.jobs, phase.files) |*job, files| {
            if (job.outcome == .not_run or (job.outcome == .passed) != is_passed_group) {
                continue;
            }
            try writer.writeAll("    ");
            try write_result_line(writer, job, style);
            if (!is_passed_group) {
                try writer.print("        Directory: {s}\n", .{files.working_dir});
                try writer.print("        Log:       {s}\n", .{files.log_path});
            }
        }
    }
}

//
// Writes the counts line, such as `Passed 4, failed 1, timed out 0, stopped 0, not run 0.`, on a
// terminal in green when every test passed and in red when any did not.
//
pub fn write_summary(
    writer: *Writer,
    counts: *const lane_scheduler.OutcomeCounts,
    style: Style,
) Writer.Error!void {
    const is_all_passed = counts.failed == 0 and counts.timed_out == 0 and counts.stopped == 0;
    try writer.writeAll("\n");
    try write_color_start(writer, style, if (is_all_passed) color_green else color_red);
    try writer.print("Passed {d}, failed {d}, timed out {d}, stopped {d}, not run {d}.", .{
        counts.passed,
        counts.failed,
        counts.timed_out,
        counts.stopped,
        counts.not_run,
    });
    try write_color_end(writer, style);
    try writer.writeAll("\n");
}

//
// Writes the command that reruns each failed or timed out test once, one lane at a time, so the
// person can debug the failures with their output on the terminal. Writes no text when every test
// passed. `suite_path` is the `--suite` value the run was given, if any, so the rerun uses the
// same suite.
//
pub fn write_rerun_command(
    writer: *Writer,
    jobs: []const Job,
    suite_path: ?[]const u8,
) Writer.Error!void {
    //
    // A test name starting with `-` would be read as an option, so `--` goes before the names
    // when one does.
    //
    var is_option_like = false;
    for (jobs) |job| {
        if (is_rerun_needed(&job) and std.mem.startsWith(u8, job.test_name, "-")) {
            is_option_like = true;
        }
    }
    var is_written = false;
    for (jobs, 0..) |job, job_index| {
        if (!is_rerun_needed(&job)) {
            continue;
        }
        if (is_earlier_copy_written(jobs[0..job_index], job.test_name)) {
            continue;
        }
        assert(job.test_name.len > 0);
        if (!is_written) {
            try writer.writeAll("Rerun the failures one at a time with: smk --lanes 1 ");
            if (suite_path) |path| {
                try writer.writeAll("--suite ");
                try write_shell_word(writer, path);
                try writer.writeAll(" ");
            }
            if (is_option_like) {
                try writer.writeAll("-- ");
            }
            is_written = true;
        } else {
            try writer.writeAll(",");
        }
        try writer.writeAll(job.test_name);
    }
    if (is_written) {
        try writer.writeAll("\n");
    }
}

//
// Reports whether a job's test belongs in the rerun command.
//
fn is_rerun_needed(job: *const Job) bool {
    return job.outcome == .failed or job.outcome == .timed_out;
}

//
// Reports whether an earlier copy of `test_name` is already in the rerun command, so a test
// failed by several `--repeat` copies is named once.
//
fn is_earlier_copy_written(earlier_jobs: []const Job, test_name: []const u8) bool {
    for (earlier_jobs) |job| {
        if (is_rerun_needed(&job) and std.mem.eql(u8, job.test_name, test_name)) {
            return true;
        }
    }
    return false;
}

//
// The note added to a job's log when it left processes running: smk killed them, or, when one
// survived the kill, smk could not.
//
pub fn leftover_note(is_unkillable: bool) []const u8 {
    if (is_unkillable) {
        return "\nsmk: processes this job started were still running after it ended. smk " ++
            "could not kill all of them, so some are still running; one smk may not signal, " ++
            "such as one started through sudo, has to be stopped by the job.\n";
    }
    return "\nsmk: processes this job started were still running after it ended. " ++
        "smk killed them.\n";
}

//
// The line written when the run left processes running after it ended: smk killed them, or,
// when one survived the kill, smk could not.
//
pub fn run_leftover_note(is_unkillable: bool) []const u8 {
    if (is_unkillable) {
        return "smk: processes the run started were still running after it ended. smk could " ++
            "not kill all of them, so some are still running. A test must stop what it " ++
            "starts, and teardown.sh what setup.sh starts.\n";
    }
    return "smk: processes the run started were still running after it ended. smk killed " ++
        "them. A test must stop what it starts, and teardown.sh what setup.sh starts.\n";
}

//
// Writes `word` so a shell reads it back as it is: unchanged when it holds only characters no
// shell treats specially, otherwise in single quotes, with each single quote written as `'\''`.
//
pub fn write_shell_word(writer: *Writer, word: []const u8) Writer.Error!void {
    var is_plain = word.len > 0;
    for (word) |word_char| {
        if (!is_plain_shell_char(word_char)) {
            is_plain = false;
        }
    }
    if (is_plain) {
        try writer.writeAll(word);
        return;
    }
    try writer.writeAll("'");
    for (word) |word_char| {
        if (word_char == '\'') {
            try writer.writeAll("'\\''");
        } else {
            try writer.writeByte(word_char);
        }
    }
    try writer.writeAll("'");
}

//
// Reports whether a shell reads `char` as itself in any position of a word.
//
fn is_plain_shell_char(char: u8) bool {
    if (std.ascii.isAlphanumeric(char)) {
        return true;
    }
    return std.mem.indexOfScalar(u8, "/._-+,:@%", char) != null;
}

//
// Writes a line noting smk could not delete `path`, and why, when `delete_error` holds an error.
// The run's result stays as the tests decided it: a leftover directory is reported, not failed.
//
pub fn write_delete_failure(out: *Writer, path: []const u8, delete_error: ?anyerror) !void {
    if (delete_error) |err| {
        try out.print("smk could not delete {s}: {s}.\n", .{ path, @errorName(err) });
    }
}

//
// Returns the text of a job's log as read, or a line giving why smk could not read it, as when a
// test deletes its own directory or takes away smk's access to it. The report goes on either way.
// Allocates from `arena`.
//
pub fn log_text_of(arena: std.mem.Allocator, read_result: anyerror![]u8) ![]const u8 {
    const text = read_result catch |err| {
        return std.fmt.allocPrint(arena, "smk could not read this file: {s}.\n", .{
            @errorName(err),
        });
    };
    return text;
}

test {
    _ = @import("report.test.zig");
}
