//
// Tests live-view.zig: the pure pieces the lanes view is drawn from, and each view writing into
// memory as jobs start, write output and finish.
//

const std = @import("std");
const live_view = @import("live-view.zig");
const lane_scheduler = @import("../run/lane-scheduler.zig");
const report = @import("report.zig");

const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;
const Writer = std.Io.Writer;

//
// A view writing into memory, with the arena its lanes come from.
//
const TestView = struct {
    //
    // Owns the view's lanes.
    //
    arena: std.heap.ArenaAllocator,
    //
    // What the view printed.
    //
    output: Writer.Allocating,
    //
    // The view.
    //
    view: *live_view.LiveView,

    //
    // Frees the view and what it printed.
    //
    fn deinit(test_view: *TestView) void {
        live_view.deinit(test_view.view);
        test_view.output.deinit();
        test_view.arena.deinit();
    }
};

//
// Makes a view with `lane_count` lanes writing into memory. The result must not move, because the
// view points at its output.
//
fn make_view(
    test_view: *TestView,
    settings: live_view.ViewSettings,
    lane_count: u32,
) !void {
    const allocator = std.testing.allocator;
    test_view.arena = .init(allocator);
    test_view.output = .init(allocator);
    test_view.view = try live_view.init(
        test_view.arena.allocator(),
        allocator,
        &test_view.output.writer,
        settings,
        lane_count,
    );
}

//
// Builds a finished job that ran in `lane`.
//
fn finished_job(label: []const u8, lane: u32, outcome: lane_scheduler.Outcome) lane_scheduler.Job {
    var exit_code: u8 = 0;
    if (outcome != .passed) {
        exit_code = 1;
    }
    return .{
        .label = label,
        .test_name = label,
        .timeout_ms = 60_000,
        .state = .finished,
        .outcome = outcome,
        .exit_status = .{ .exited = exit_code },
        .duration_ms = 1200,
        .lane = lane,
    };
}

//
// Returns the progress bar the lanes view shows for `finished_count` of `job_count` jobs, made
// with the arena's allocator.
//
fn progress_bar(
    allocator: std.mem.Allocator,
    finished_count: usize,
    job_count: usize,
) ![]const u8 {
    var output: Writer.Allocating = .init(allocator);
    try live_view.write_progress_bar(&output.writer, finished_count, job_count);
    return output.written();
}

//
// The tail keeps the newest bytes, dropping the oldest when full, and a write larger than the tail
// leaves only its own end.
//
test "append_tail keeps the newest bytes" {
    var tail: [8]u8 = undefined;
    var tail_len = live_view.append_tail(&tail, 0, "abc");
    try expectEqualStrings("abc", tail[0..tail_len]);
    tail_len = live_view.append_tail(&tail, tail_len, "defg");
    try expectEqualStrings("abcdefg", tail[0..tail_len]);
    tail_len = live_view.append_tail(&tail, tail_len, "hij");
    try expectEqualStrings("cdefghij", tail[0..tail_len]);
    tail_len = live_view.append_tail(&tail, tail_len, "0123456789");
    try expectEqualStrings("23456789", tail[0..tail_len]);
}

//
// The last lines come oldest first; a final newline ends the last line, text after it is a line
// still being written, and empty lines count.
//
test "last_lines" {
    var buffer: [3][]const u8 = undefined;
    var lines = live_view.last_lines("one\ntwo\nthree\nfour\n", &buffer);
    try expectEqual(@as(usize, 3), lines.len);
    try expectEqualStrings("two", lines[0]);
    try expectEqualStrings("four", lines[2]);

    lines = live_view.last_lines("one\n\npartial", &buffer);
    try expectEqual(@as(usize, 3), lines.len);
    try expectEqualStrings("one", lines[0]);
    try expectEqualStrings("", lines[1]);
    try expectEqualStrings("partial", lines[2]);

    lines = live_view.last_lines("only", &buffer);
    try expectEqual(@as(usize, 1), lines.len);
    try expectEqualStrings("only", lines[0]);

    try expectEqual(@as(usize, 0), live_view.last_lines("", &buffer).len);
    try expectEqual(@as(usize, 0), live_view.last_lines("text", buffer[0..0]).len);
}

//
// Writes `line` as the lanes view shows it, cut to `columns`, and checks the text.
//
fn expect_display_line(line: []const u8, columns: u32, expected: []const u8) !void {
    var output: Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();
    try live_view.write_display_line(&output.writer, line, columns);
    try expectEqualStrings(expected, output.written());
}

//
// A shown line keeps what follows its last carriage return, loses terminal codes and control
// characters, turns tabs into spaces and is cut to the width, counting a UTF-8 character as one
// column.
//
test "write_display_line" {
    try expect_display_line("plain", 80, "plain");
    try expect_display_line("crlf line\r", 80, "crlf line");
    try expect_display_line("10%\r50%\r90%", 80, "90%");
    try expect_display_line("\x1b[31mred\x1b[0m text", 80, "red text");
    try expect_display_line("a\tb\x07c\x7f", 80, "a bc");
    try expect_display_line("abcdefgh", 5, "abcde");
    try expect_display_line("h\xc3\xa9llo", 3, "h\xc3\xa9l");
    try expect_display_line("\x1b]0;title\x07after", 80, "after");
}

//
// Each kind of terminal code is skipped whole, and a code cut short by the end of the text ends
// there.
//
test "skip_escape" {
    try expectEqual(@as(usize, 5), live_view.skip_escape("\x1b[31mx", 0));
    try expectEqual(@as(usize, 4), live_view.skip_escape("\x1b[31", 0));
    try expectEqual(@as(usize, 1), live_view.skip_escape("\x1b", 0));
    try expectEqual(@as(usize, 2), live_view.skip_escape("\x1b(x", 0));
    try expectEqual(@as(usize, 7), live_view.skip_escape("\x1b]0;ab\x07x", 0));
    try expectEqual(@as(usize, 8), live_view.skip_escape("\x1b]0;ab\x1b\\x", 0));
    try expectEqual(@as(usize, 7), live_view.skip_escape("\x1b]0;ab\x1b", 0));
    try expectEqual(@as(usize, 6), live_view.skip_escape("\x1b]0;ab", 0));
}

//
// Blocks get every line asked for when they fit, fewer lines before fewer blocks, and with more
// busy lanes than rows the rest are counted on one line.
//
test "plan_layout" {
    try expectEqual(
        live_view.Layout{ .lanes_shown = 0, .lines_per_lane = 0 },
        live_view.plan_layout(0, 5, 24),
    );
    try expectEqual(
        live_view.Layout{ .lanes_shown = 3, .lines_per_lane = 5 },
        live_view.plan_layout(3, 5, 24),
    );
    try expectEqual(
        live_view.Layout{ .lanes_shown = 5, .lines_per_lane = 3 },
        live_view.plan_layout(5, 5, 24),
    );
    try expectEqual(
        live_view.Layout{ .lanes_shown = 9, .lines_per_lane = 0 },
        live_view.plan_layout(30, 5, 12),
    );
    try expectEqual(
        live_view.Layout{ .lanes_shown = 0, .lines_per_lane = 0 },
        live_view.plan_layout(2, 5, 1),
    );
}

//
// A size of zero or a failed read gives the default size.
//
test "terminal_size_of" {
    const read: std.posix.winsize = .{ .row = 50, .col = 120, .xpixel = 0, .ypixel = 0 };
    try expectEqual(
        live_view.TerminalSize{ .columns = 120, .rows = 50 },
        live_view.terminal_size_of(0, read),
    );
    try expectEqual(live_view.terminal_size_default, live_view.terminal_size_of(-1, read));
    var empty = read;
    empty.col = 0;
    try expectEqual(live_view.terminal_size_default, live_view.terminal_size_of(0, empty));
    empty = read;
    empty.row = 0;
    try expectEqual(live_view.terminal_size_default, live_view.terminal_size_of(0, empty));
}

//
// The full view prints each line with its lane and job as the line ends, splits a line longer than
// its buffer, finishes a line left open when the job ends, and prints the result line after it.
//
test "the full view prints every line with its lane" {
    var test_view: TestView = undefined;
    try make_view(&test_view, .{ .mode = .full, .lines = 5, .is_terminal = false }, 2);
    defer test_view.deinit();
    const view = test_view.view;

    live_view.begin_phase(view, 2);
    try live_view.start_job(view, 1, "alpha", 0);
    try live_view.start_job(view, 2, "beta", 0);
    const alpha = live_view.lane_writer(view, 1);
    const beta = live_view.lane_writer(view, 2);
    try alpha.writeAll("one\ntw");
    try beta.writeAll("first\n");
    try alpha.writeAll("o\nopen");
    var vector = [_][]const u8{ "x", "y\n" };
    try beta.writeVecAll(&vector);
    try beta.splatBytesAll("z\n", 2);
    const alpha_job = finished_job("alpha", 1, .failed);
    try live_view.finish_job(view, &alpha_job, 100);
    const beta_job = finished_job("beta", 2, .passed);
    try live_view.finish_job(view, &beta_job, 100);
    try live_view.end_phase(view);

    try expectEqualStrings(
        "RUNNING   alpha (lane 1)\n" ++
            "RUNNING   beta (lane 2)\n" ++
            "[1 alpha] one\n" ++
            "[2 beta] first\n" ++
            "[1 alpha] two\n" ++
            "[2 beta] xy\n" ++
            "[2 beta] z\n" ++
            "[2 beta] z\n" ++
            "[1 alpha] open\n" ++
            "FAILED    alpha (exit 1, 1.2s)\n" ++
            "PASSED    beta (1.2s)\n",
        test_view.output.written(),
    );

    test_view.output.clearRetainingCapacity();
    try live_view.start_job(view, 1, "long", 0);
    const long_line = [_]u8{'a'} ** (live_view.line_bytes_max + 3);
    try live_view.lane_writer(view, 1).writeAll(&long_line);
    const long_job = finished_job("long", 1, .passed);
    try live_view.finish_job(view, &long_job, 100);
    const written = test_view.output.written();
    try expectEqual(
        @as(usize, 2),
        std.mem.count(u8, written, "[1 long] "),
    );
    try expect(std.mem.endsWith(u8, written, "[1 long] aaa\nPASSED    long (1.2s)\n"));
}

//
// Away from a terminal the lanes view prints each job's result line followed by its last lines
// of output, cleaned for display, and no text while the job runs.
//
test "the lanes view away from a terminal prints the last lines after each result" {
    var test_view: TestView = undefined;
    try make_view(&test_view, .{ .mode = .lanes, .lines = 2, .is_terminal = false }, 1);
    defer test_view.deinit();
    const view = test_view.view;

    live_view.begin_phase(view, 2);
    try live_view.start_job(view, 1, "alpha", 0);
    try live_view.lane_writer(view, 1).writeAll("one\ntwo\n\x1b[32mthree\x1b[0m\n");
    try live_view.refresh(view, 5000);
    try expectEqualStrings("", test_view.output.written());
    const alpha_job = finished_job("alpha", 1, .passed);
    try live_view.finish_job(view, &alpha_job, 100);

    try live_view.start_job(view, 1, "quiet", 0);
    const quiet_job = finished_job("quiet", 1, .failed);
    try live_view.finish_job(view, &quiet_job, 100);
    try live_view.end_phase(view);

    try expectEqualStrings(
        "PASSED    alpha (1.2s)\n" ++
            "    two\n" ++
            "    three\n" ++
            "FAILED    quiet (exit 1, 1.2s)\n",
        test_view.output.written(),
    );
}

//
// On a terminal the lanes view draws a status line and a block per busy lane, redraws only when
// something changed and enough time has passed or a second has gone by, puts result lines above
// the blocks, and takes the blocks away at the end of the phase.
//
test "the lanes view on a terminal redraws its blocks" {
    var test_view: TestView = undefined;
    try make_view(&test_view, .{
        .mode = .lanes,
        .lines = 2,
        .is_terminal = true,
        .terminal_size = .{ .columns = 30, .rows = 24 },
    }, 2);
    defer test_view.deinit();
    const view = test_view.view;
    const output = &test_view.output;
    const arena = test_view.arena.allocator();
    const spinner_frame = live_view.spinner_frame;

    live_view.begin_phase(view, 3);
    try live_view.start_job(view, 1, "alpha", 0);
    try live_view.start_job(view, 2, "beta", 0);
    try live_view.lane_writer(view, 1).writeAll("one\ntwo\nthree\n");
    try live_view.lane_writer(view, 2).writeAll("a line far too long for thirty columns\n");
    try live_view.refresh(view, 1500);
    try expectEqualStrings(try std.fmt.allocPrint(arena, "smk: {s} 0\n" ++
        "[1] {s} alpha (1.5s)\n" ++
        "    two\n" ++
        "    three\n" ++
        "[2] {s} beta (1.5s)\n" ++
        "    a line far too long for t\n", .{
        try progress_bar(arena, 0, 3),
        spinner_frame(1500, 1),
        spinner_frame(1500, 2),
    }), output.written());

    output.clearRetainingCapacity();
    try live_view.refresh(view, 1550);
    try expectEqualStrings("", output.written());
    try live_view.lane_writer(view, 1).writeAll("four\n");
    try live_view.refresh(view, 1550);
    try expectEqualStrings("", output.written());
    try live_view.refresh(view, 1600);
    try expect(std.mem.startsWith(u8, output.written(), "\x1b[6F\x1b[J"));

    output.clearRetainingCapacity();
    try live_view.refresh(view, 2600);
    const alpha_line = try std.fmt.allocPrint(arena, "[1] {s} alpha (2.6s)", .{
        spinner_frame(2600, 1),
    });
    try expect(std.mem.indexOf(u8, output.written(), alpha_line) != null);

    output.clearRetainingCapacity();
    const alpha_job = finished_job("alpha", 1, .failed);
    try live_view.finish_job(view, &alpha_job, 2700);
    try expectEqualStrings(try std.fmt.allocPrint(arena, "\x1b[6F\x1b[J" ++
        "FAILED    alpha (exit 1, 1.2s)\n" ++
        "smk: {s} 1\n" ++
        "[2] {s} beta (2.7s)\n" ++
        "    a line far too long for t\n", .{
        try progress_bar(arena, 1, 3),
        spinner_frame(2700, 2),
    }), output.written());

    output.clearRetainingCapacity();
    try live_view.end_phase(view);
    try expectEqualStrings("\x1b[3F\x1b[J", output.written());
    output.clearRetainingCapacity();
    try live_view.end_phase(view);
    try expectEqualStrings("", output.written());
}

//
// A phase stopped by an error leaves jobs in their lanes; ending it frees them and puts out the
// full view's unfinished lines, so the next phase can start a job in any lane.
//
test "end_phase frees the lanes of a stopped phase" {
    var test_view: TestView = undefined;
    try make_view(&test_view, .{ .mode = .full, .lines = 5, .is_terminal = false }, 1);
    defer test_view.deinit();
    const view = test_view.view;

    try live_view.start_job(view, 1, "alpha", 0);
    try live_view.lane_writer(view, 1).writeAll("half a line");
    try live_view.end_phase(view);
    try live_view.start_job(view, 1, "teardown", 0);
    try expectEqualStrings(
        "RUNNING   alpha (lane 1)\n" ++
            "[1 alpha] half a line\n" ++
            "RUNNING   teardown (lane 1)\n",
        test_view.output.written(),
    );
}

//
// With more busy lanes than the screen holds, the lanes view counts the rest on one line.
//
test "the lanes view counts the lanes that do not fit" {
    var test_view: TestView = undefined;
    try make_view(&test_view, .{
        .mode = .lanes,
        .lines = 5,
        .is_terminal = true,
        .terminal_size = .{ .columns = 80, .rows = 5 },
    }, 4);
    defer test_view.deinit();
    const view = test_view.view;

    live_view.begin_phase(view, 4);
    try live_view.start_job(view, 1, "a", 0);
    try live_view.start_job(view, 2, "b", 0);
    try live_view.start_job(view, 3, "c", 0);
    try live_view.start_job(view, 4, "d", 0);
    try live_view.refresh(view, 200);
    const arena = test_view.arena.allocator();
    try expectEqualStrings(try std.fmt.allocPrint(
        arena,
        "smk: {s} 0 of 4 finished, 4 running, 0 failed.\n" ++
            "[1] {s} a (0.2s)\n" ++
            "[2] {s} b (0.2s)\n" ++
            "... and 2 more running.\n",
        .{
            try progress_bar(arena, 0, 4),
            live_view.spinner_frame(200, 1),
            live_view.spinner_frame(200, 2),
        },
    ), test_view.output.written());
}

//
// Without a size given, the lanes view reads the terminal's, and falls back to the default size
// when standard output is not a terminal, as under the test runner.
//
test "the lanes view reads the terminal size" {
    var test_view: TestView = undefined;
    try make_view(&test_view, .{ .mode = .lanes, .lines = 1, .is_terminal = true }, 1);
    defer test_view.deinit();
    const view = test_view.view;

    live_view.begin_phase(view, 1);
    try live_view.start_job(view, 1, "alpha", 0);
    try live_view.refresh(view, 200);
    const arena = test_view.arena.allocator();
    const spinner = live_view.spinner_frame(200, 1);
    const alpha_line = try std.fmt.allocPrint(arena, "[1] {s} alpha (0.2s)\n", .{spinner});
    try expect(std.mem.indexOf(u8, test_view.output.written(), alpha_line) != null);
}

//
// The erase codes move up over the drawn lines and clear below, and are left out when no line is
// drawn.
//
test "write_erase" {
    var output: Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();
    try live_view.write_erase(&output.writer, 0);
    try live_view.write_erase(&output.writer, 4);
    try expectEqualStrings("\x1b[4F\x1b[J", output.written());
}

//
// Each lane's spinner moves on one frame every tenth of a second, lanes side by side show
// different frames, and the frames go round.
//
test "spinner_frame" {
    const spinner_frame = live_view.spinner_frame;
    try expect(!std.mem.eql(u8, spinner_frame(0, 1), spinner_frame(100, 1)));
    try expectEqualStrings(spinner_frame(0, 1), spinner_frame(99, 1));
    try expectEqualStrings(spinner_frame(100, 1), spinner_frame(0, 2));
    try expect(!std.mem.eql(u8, spinner_frame(0, 1), spinner_frame(0, 2)));
    try expectEqualStrings(spinner_frame(-500, 1), spinner_frame(0, 1));

    var frame_count: u32 = 1;
    while (!std.mem.eql(u8, spinner_frame(frame_count * 100, 1), spinner_frame(0, 1))) {
        frame_count += 1;
    }
    try expect(frame_count >= 4);
}

//
// The progress bar fills in the share of jobs finished, and is full when a phase has no jobs.
//
test "write_progress_bar" {
    const arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    var arena = arena_state;
    defer arena.deinit();
    const allocator = arena.allocator();

    const empty = try progress_bar(allocator, 0, 4);
    const quarter = try progress_bar(allocator, 1, 4);
    const full = try progress_bar(allocator, 4, 4);
    try expectEqualStrings(full, try progress_bar(allocator, 0, 0));
    try expect(std.mem.startsWith(u8, empty, "["));
    try expect(std.mem.endsWith(u8, empty, "]"));
    try expect(!std.mem.eql(u8, empty, quarter));
    try expect(!std.mem.eql(u8, quarter, full));

    const width = live_view.progress_bar_width;
    const done = full[1..][0 .. (full.len - 2) / width];
    const left = empty[1..][0 .. (empty.len - 2) / width];
    try expectEqual(width / 4, std.mem.count(u8, quarter, done));
    try expectEqual(width - width / 4, std.mem.count(u8, quarter, left));
}

//
// With colour on, the full view writes RUNNING in cyan, and the lanes view writes its status line
// in bold while every job passes and in red once one does not, and each lane's line in cyan.
//
test "the views write in colour" {
    const color = report.Style{ .is_color = true };
    var full_view: TestView = undefined;
    try make_view(&full_view, .{
        .mode = .full,
        .lines = 5,
        .is_terminal = true,
        .style = color,
    }, 1);
    defer full_view.deinit();
    try live_view.start_job(full_view.view, 1, "alpha", 0);
    try expectEqualStrings(
        "\x1b[36mRUNNING  \x1b[0m alpha (lane 1)\n",
        full_view.output.written(),
    );

    var test_view: TestView = undefined;
    try make_view(&test_view, .{
        .mode = .lanes,
        .lines = 1,
        .is_terminal = true,
        .terminal_size = .{ .columns = 80, .rows = 24 },
        .style = color,
    }, 2);
    defer test_view.deinit();
    const view = test_view.view;
    const output = &test_view.output;

    live_view.begin_phase(view, 2);
    try live_view.start_job(view, 1, "alpha", 0);
    try live_view.start_job(view, 2, "beta", 0);
    try live_view.refresh(view, 200);
    try expect(std.mem.startsWith(u8, output.written(), "\x1b[1msmk: "));
    try expect(std.mem.indexOf(u8, output.written(), "\x1b[36m[1] ") != null);

    output.clearRetainingCapacity();
    const alpha_job = finished_job("alpha", 1, .failed);
    try live_view.finish_job(view, &alpha_job, 300);
    try expect(std.mem.indexOf(u8, output.written(), "\x1b[1;31msmk: ") != null);
}

//
// While a job runs, the lanes view redraws every tenth of a second with no new output, so the
// spinner turns, and once no job runs it stays as it is.
//
test "the lanes view animates only while a job runs" {
    var test_view: TestView = undefined;
    try make_view(&test_view, .{
        .mode = .lanes,
        .lines = 1,
        .is_terminal = true,
        .terminal_size = .{ .columns = 80, .rows = 24 },
    }, 1);
    defer test_view.deinit();
    const view = test_view.view;
    const output = &test_view.output;

    live_view.begin_phase(view, 1);
    try live_view.start_job(view, 1, "alpha", 0);
    try live_view.refresh(view, 100);
    output.clearRetainingCapacity();
    try live_view.refresh(view, 150);
    try expectEqualStrings("", output.written());
    try live_view.refresh(view, 200);
    try expect(output.written().len > 0);

    const alpha_job = finished_job("alpha", 1, .passed);
    try live_view.finish_job(view, &alpha_job, 300);
    output.clearRetainingCapacity();
    try live_view.refresh(view, 5000);
    try expectEqualStrings("", output.written());
}
