//
// Tests report.zig: writes every kind of result line, the parts of the failure details, the result
// lists, the summary and the rerun command into memory and checks the text.
//

const std = @import("std");
const report = @import("report.zig");
const lane_scheduler = @import("../run/lane-scheduler.zig");

const expectEqualStrings = std.testing.expectEqualStrings;
const Job = lane_scheduler.Job;

//
// Builds a finished job with the given outcome, exit status and duration.
//
fn finished_job(
    label: []const u8,
    outcome: lane_scheduler.Outcome,
    exit_status: ?lane_scheduler.ExitStatus,
    duration_ms: i64,
) Job {
    return .{
        .label = label,
        .test_name = label,
        .timeout_ms = 300_000,
        .state = .finished,
        .outcome = outcome,
        .exit_status = exit_status,
        .duration_ms = duration_ms,
    };
}

//
// Writes the result line for `job` and checks it.
//
fn expect_result_line(job: Job, expected: []const u8) !void {
    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();

    try report.write_result_line(&output.writer, &job, .plain);
    try expectEqualStrings(expected, output.written());
}

//
// Each outcome has its own word, and a failure says why.
//
test "write_result_line covers every outcome" {
    try expect_result_line(
        finished_job("version", .passed, .{ .exited = 0 }, 1234),
        "PASSED    version (1.2s)\n",
    );
    try expect_result_line(
        finished_job("deploy", .failed, .{ .exited = 3 }, 50),
        "FAILED    deploy (exit 3, 0.0s)\n",
    );
    try expect_result_line(
        finished_job("deploy", .failed, .{ .signaled = 9 }, 10_000),
        "FAILED    deploy (killed by signal 9, 10.0s)\n",
    );
    try expect_result_line(
        finished_job("deploy", .failed, null, 0),
        "FAILED    deploy (could not start, 0.0s)\n",
    );
    var leftover = finished_job("deploy#2", .failed, .{ .exited = 0 }, 900);
    leftover.has_leftover = true;
    try expect_result_line(leftover, "FAILED    deploy#2 (left processes running, 0.9s)\n");
    try expect_result_line(
        finished_job("slow", .timed_out, .{ .signaled = 15 }, 300_100),
        "TIMED OUT slow (limit 300s, 300.1s)\n",
    );
    try expect_result_line(
        finished_job("other", .stopped, .{ .signaled = 15 }, 20),
        "STOPPED   other (0.0s)\n",
    );
}

//
// The heading of a failed job's details is its result line and its working directory.
//
test "write_failure_heading" {
    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();

    const job = finished_job("deploy", .failed, .{ .exited = 1 }, 1500);
    try report.write_failure_heading(&output.writer, &job, "/runs/a/tests/deploy", .plain);
    try expectEqualStrings(
        "\n===== FAILED    deploy (exit 1, 1.5s)\nWorking directory: /runs/a/tests/deploy\n",
        output.written(),
    );
}

//
// A listing names each directory with a slash, each file with its size when known, counts the
// entries left out, names a problem, and says when the directory is empty.
//
// A test's list entry is its name, then each line of its description indented under it; a test
// without a description is its name alone. Every entry but the first starts with a blank line, and
// in colour the name is bold cyan.
//
test "write_list_entry" {
    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();

    const description = "Prints the version.\nExits 0.\n";
    try report.write_list_entry(&output.writer, "version", description, true, .plain);
    try report.write_list_entry(&output.writer, "hello", null, false, .plain);
    try report.write_list_entry(&output.writer, "bye", "Says bye.", false, .{ .is_color = true });
    try expectEqualStrings(
        "version\n" ++
            "    Prints the version.\n" ++
            "    Exits 0.\n" ++
            "\n" ++
            "hello\n" ++
            "\n" ++
            "\x1b[1;36mbye\x1b[0m\n" ++
            "    Says bye.\n",
        output.written(),
    );
}

//
test "write_listing" {
    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();

    const entries = [_]report.ListingEntry{
        .{ .path = "cache", .is_directory = true, .size = null },
        .{ .path = "cache/data.json", .is_directory = false, .size = 12 },
        .{ .path = "socket", .is_directory = false, .size = null },
    };
    try report.write_listing(&output.writer, "/t/tmp", &entries, 5, error.AccessDenied);
    try report.write_listing(&output.writer, "/u/tmp", &.{}, 0, null);
    try expectEqualStrings(
        "Temporary directory: /t/tmp\n" ++
            "    cache/\n" ++
            "    cache/data.json (12 bytes)\n" ++
            "    socket\n" ++
            "    ... and 2 more.\n" ++
            "    smk could not read everything in the test's directory: AccessDenied.\n" ++
            "Temporary directory: /u/tmp\n" ++
            "    (empty)\n",
        output.written(),
    );
}

//
// A log is printed under a line naming it, with a final newline added when missing, and an empty
// log says so.
//
test "write_log_file" {
    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();

    try report.write_log_file(&output.writer, "/r/deploy/output.log", "line one\nline two");
    try report.write_log_file(&output.writer, "/r/plan/output.log", "");
    try report.write_log_file(&output.writer, "/r/apply/output.log", "done\n");
    try expectEqualStrings(
        "----- /r/deploy/output.log\nline one\nline two\n" ++
            "----- /r/plan/output.log\n(empty)\n" ++
            "----- /r/apply/output.log\ndone\n",
        output.written(),
    );
}

//
// A log longer than the limit is printed from the first whole line in its last log_bytes_max
// bytes, after a line saying how much was left out. Without a newline in that part, all of it is
// printed.
//
test "write_log_file cuts a long log" {
    const allocator = std.testing.allocator;
    var output: std.Io.Writer.Allocating = .init(allocator);
    defer output.deinit();

    const long_text = try allocator.alloc(u8, report.log_bytes_max + 10);
    defer allocator.free(long_text);
    @memset(long_text, 'a');
    long_text[20] = '\n';
    long_text[long_text.len - 1] = '\n';
    try report.write_log_file(&output.writer, "/r/output.log", long_text);
    const written = output.written();
    try std.testing.expect(std.mem.startsWith(
        u8,
        written,
        "----- /r/output.log\n(The first 21 bytes are left out here; the file holds them.)\naaa",
    ));
    try std.testing.expect(std.mem.endsWith(u8, written, "aaa\n"));

    output.clearRetainingCapacity();
    @memset(long_text, 'b');
    try report.write_log_file(&output.writer, "/r/output.log", long_text);
    try std.testing.expect(std.mem.startsWith(
        u8,
        output.written(),
        "----- /r/output.log\n(The first 10 bytes are left out here; the file holds them.)\nbbb",
    ));
}

//
// The result lists give the jobs that passed, then the ones that ran and did not, across phases,
// and leave out jobs that never ran and empty groups.
//
test "write_result_lists" {
    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();

    const setup = [_]Job{finished_job("setup", .passed, .{ .exited = 0 }, 100)};
    var not_run = finished_job("later", .not_run, null, 0);
    not_run.state = .finished;
    const tests = [_]Job{
        finished_job("alpha", .passed, .{ .exited = 0 }, 200),
        finished_job("beta", .failed, .{ .exited = 2 }, 300),
        not_run,
        finished_job("gamma", .timed_out, .{ .signaled = 15 }, 300_000),
    };
    const setup_files = [_]report.JobFiles{.{
        .working_dir = "/suite",
        .log_path = "/runs/a/setup/setup.log",
    }};
    const tests_files = [_]report.JobFiles{
        .{ .working_dir = "/runs/a/tests/alpha", .log_path = "/runs/a/tests/alpha/output.log" },
        .{ .working_dir = "/runs/a/tests/beta", .log_path = "/runs/a/tests/beta/output.log" },
        .{ .working_dir = "/runs/a/tests/later", .log_path = "/runs/a/tests/later/output.log" },
        .{ .working_dir = "/runs/a/tests/gamma", .log_path = "/runs/a/tests/gamma/output.log" },
    };
    const setup_results: report.PhaseResults = .{ .jobs = &setup, .files = &setup_files };
    const tests_results: report.PhaseResults = .{ .jobs = &tests, .files = &tests_files };
    try report.write_result_lists(&output.writer, &.{ setup_results, tests_results }, .plain);
    try expectEqualStrings(
        "\nPassed (2):\n" ++
            "    PASSED    setup (0.1s)\n" ++
            "    PASSED    alpha (0.2s)\n" ++
            "\nDid not pass (2):\n" ++
            "    FAILED    beta (exit 2, 0.3s)\n" ++
            "        Directory: /runs/a/tests/beta\n" ++
            "        Log:       /runs/a/tests/beta/output.log\n" ++
            "    TIMED OUT gamma (limit 300s, 300.0s)\n" ++
            "        Directory: /runs/a/tests/gamma\n" ++
            "        Log:       /runs/a/tests/gamma/output.log\n",
        output.written(),
    );

    output.clearRetainingCapacity();
    try report.write_result_lists(&output.writer, &.{setup_results}, .plain);
    try expectEqualStrings("\nPassed (1):\n    PASSED    setup (0.1s)\n", output.written());
}

//
// The summary names every count.
//
test "write_summary" {
    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();

    const counts: lane_scheduler.OutcomeCounts = .{
        .passed = 4,
        .failed = 1,
        .timed_out = 2,
        .stopped = 3,
        .not_run = 5,
    };
    try report.write_summary(&output.writer, &counts, .plain);
    try expectEqualStrings(
        "\nPassed 4, failed 1, timed out 2, stopped 3, not run 5.\n",
        output.written(),
    );
}

//
// In colour, the summary is red when a test did not pass and green when every test passed.
//
test "write_summary in colour" {
    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();

    const color: report.Style = .{ .is_color = true };
    const failed: lane_scheduler.OutcomeCounts = .{
        .passed = 1,
        .failed = 1,
        .timed_out = 0,
        .stopped = 0,
        .not_run = 0,
    };
    try report.write_summary(&output.writer, &failed, color);
    try expectEqualStrings(
        "\n\x1b[1;31mPassed 1, failed 1, timed out 0, stopped 0, not run 0.\x1b[0m\n",
        output.written(),
    );

    output.clearRetainingCapacity();
    const passed: lane_scheduler.OutcomeCounts = .{
        .passed = 2,
        .failed = 0,
        .timed_out = 0,
        .stopped = 0,
        .not_run = 0,
    };
    try report.write_summary(&output.writer, &passed, color);
    try expectEqualStrings(
        "\n\x1b[32mPassed 2, failed 0, timed out 0, stopped 0, not run 0.\x1b[0m\n",
        output.written(),
    );
}

//
// In colour, each result word has its own colour and the rest of the line keeps the terminal's.
//
test "write_result_line in colour" {
    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();

    const color: report.Style = .{ .is_color = true };
    const passed = finished_job("version", .passed, .{ .exited = 0 }, 1234);
    try report.write_result_line(&output.writer, &passed, color);
    try expectEqualStrings("\x1b[32mPASSED   \x1b[0m version (1.2s)\n", output.written());

    output.clearRetainingCapacity();
    const stopped = finished_job("slow", .stopped, .{ .signaled = 15 }, 100);
    try report.write_result_line(&output.writer, &stopped, color);
    try expectEqualStrings("\x1b[33mSTOPPED  \x1b[0m slow (0.1s)\n", output.written());

    output.clearRetainingCapacity();
    const failed = finished_job("deploy", .failed, .{ .exited = 1 }, 1500);
    try report.write_failure_heading(&output.writer, &failed, "/runs/a/tests/deploy", color);
    try expectEqualStrings(
        "\n\x1b[1m=====\x1b[0m \x1b[1;31mFAILED   \x1b[0m deploy (exit 1, 1.5s)\n" ++
            "Working directory: /runs/a/tests/deploy\n",
        output.written(),
    );
}

//
// smk writes in colour only to a terminal, and NO_COLOR set to any text turns colour off.
//
test "is_color_wanted" {
    try std.testing.expect(report.is_color_wanted(true, null));
    try std.testing.expect(report.is_color_wanted(true, ""));
    try std.testing.expect(!report.is_color_wanted(true, "1"));
    try std.testing.expect(!report.is_color_wanted(false, null));
}

//
// The rerun command names each failed or timed out test once, in run order, and keeps the
// `--suite` the run was given.
//
test "write_rerun_command names each failure once" {
    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();

    var deploy_one = finished_job("deploy#1", .failed, .{ .exited = 1 }, 1);
    deploy_one.test_name = "deploy";
    var deploy_two = finished_job("deploy#2", .failed, .{ .exited = 1 }, 1);
    deploy_two.test_name = "deploy";
    const jobs = [_]Job{
        finished_job("version", .passed, .{ .exited = 0 }, 1),
        deploy_one,
        deploy_two,
        finished_job("slow", .timed_out, .{ .signaled = 15 }, 1),
        finished_job("other", .stopped, .{ .signaled = 15 }, 1),
    };
    try report.write_rerun_command(&output.writer, &jobs, "live-tests");
    try expectEqualStrings(
        "Rerun the failures one at a time with: smk --lanes 1 --suite live-tests deploy,slow\n",
        output.written(),
    );
}

//
// Without `--suite` the rerun command leaves it out, and with no failures nothing is written.
//
test "write_rerun_command without a suite and without failures" {
    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();

    const failed = [_]Job{finished_job("deploy", .failed, .{ .exited = 1 }, 1)};
    try report.write_rerun_command(&output.writer, &failed, null);
    try expectEqualStrings(
        "Rerun the failures one at a time with: smk --lanes 1 deploy\n",
        output.written(),
    );

    output.clearRetainingCapacity();
    const passed = [_]Job{finished_job("version", .passed, .{ .exited = 0 }, 1)};
    try report.write_rerun_command(&output.writer, &passed, null);
    try expectEqualStrings("", output.written());
}

//
// A test name starting with `-` gets `--` before the names, and a suite path a shell would split
// or change is quoted.
//
test "write_rerun_command keeps odd names and paths intact" {
    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();

    var dashed = finished_job("-dashed", .failed, .{ .exited = 1 }, 1);
    dashed.test_name = "-dashed";
    const jobs = [_]Job{dashed};
    try report.write_rerun_command(&output.writer, &jobs, "my tests/it's");
    try expectEqualStrings(
        "Rerun the failures one at a time with: smk --lanes 1 --suite 'my tests/it'\\''s' " ++
            "-- -dashed\n",
        output.written(),
    );
}

//
// Words of plain characters are written as they are; anything else, and the empty word, is
// quoted.
//
test "write_shell_word" {
    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();
    try report.write_shell_word(&output.writer, "a/b-c_1.2+x,y:z@w%");
    try report.write_shell_word(&output.writer, " ");
    try report.write_shell_word(&output.writer, "");
    try report.write_shell_word(&output.writer, "$HOME");
    try expectEqualStrings("a/b-c_1.2+x,y:z@w%' ''''$HOME'", output.written());
}

//
// Each note says whether smk killed the leftover processes or could not.
//
test "leftover notes" {
    const killed = report.leftover_note(false);
    try std.testing.expect(std.mem.indexOf(u8, killed, "smk killed them.") != null);
    const left = report.leftover_note(true);
    try std.testing.expect(std.mem.indexOf(u8, left, "could not kill") != null);
    const run_killed = report.run_leftover_note(false);
    try std.testing.expect(std.mem.indexOf(u8, run_killed, "smk killed them.") != null);
    const run_left = report.run_leftover_note(true);
    try std.testing.expect(std.mem.indexOf(u8, run_left, "could not kill") != null);
}

//
// A failed delete is reported with the path and the error; a delete that worked writes nothing.
//
test "write_delete_failure" {
    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();
    try report.write_delete_failure(&output.writer, "/runs/a", null);
    try std.testing.expectEqualStrings("", output.written());
    try report.write_delete_failure(&output.writer, "/runs/a", error.AccessDenied);
    try std.testing.expectEqualStrings(
        "smk could not delete /runs/a: AccessDenied.\n",
        output.written(),
    );
}

//
// A log is returned as read, and one smk could not read becomes a line saying why.
//
test "log_text_of" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var text = "output\n".*;
    const read = try report.log_text_of(arena.allocator(), &text);
    try std.testing.expectEqualStrings("output\n", read);
    try std.testing.expectEqualStrings(
        "smk could not read this file: FileNotFound.\n",
        try report.log_text_of(arena.allocator(), error.FileNotFound),
    );
}
