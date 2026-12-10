//
// Shows the output of the jobs that are running while a run goes on, and prints each job's result
// line in its place among that output.
//
// The lanes view keeps a block per lane holding the job running in it and the last lines of its
// output. On a terminal the blocks sit below the result lines and are redrawn as output arrives;
// elsewhere, where a redraw is impossible, each job's last lines follow its result line. The full
// view prints every line of every job as it arrives, each starting with its lane and job.
//

const std = @import("std");
const lane_scheduler = @import("../run/lane-scheduler.zig");
const options_module = @import("../config/options.zig");
const report = @import("report.zig");
const windows_process = @import("../processes/windows-process.zig");

const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Io = std.Io;
const Writer = Io.Writer;
const OutputMode = options_module.OutputMode;

//
// How many bytes of a job's latest output the lanes view keeps for each line it shows, so a
// block can be filled even when the output's lines are long.
//
const tail_bytes_per_line = 512;

//
// The fewest bytes of a job's latest output the lanes view keeps.
//
const tail_bytes_min = 4096;

//
// The longest line the full view holds back while it waits for the line's end. A longer line is
// printed in pieces of this size, so a job that writes without newlines still shows its output.
//
pub const line_bytes_max = 4096;

//
// The shortest time, in milliseconds, between two redraws of the lanes view, so a job that pours
// out output does not make smk spend its time redrawing.
//
const redraw_interval_ms = 100;

//
// How often, in milliseconds, the lanes view is redrawn while a job is running and its output is
// quiet, so each running job's spinner turns and the time it has run keeps counting up.
//
const animation_interval_ms = 100;

//
// The frames of the spinner beside each running job, one shown per animation_interval_ms. Windows
// consoles often show text in a code page without these characters, so they get plain ones.
//
const spinner_frames: []const []const u8 = if (windows_process.is_windows)
    &.{ "|", "/", "-", "\\" }
else
    &.{
        "\u{280b}", "\u{2819}", "\u{2839}", "\u{2838}", "\u{283c}",
        "\u{2834}", "\u{2826}", "\u{2827}", "\u{2807}", "\u{280f}",
    };

//
// How many characters wide the progress bar on the lanes view's status line is.
//
pub const progress_bar_width = 20;

//
// The characters of the progress bar: a finished job's share, then the share still to run.
//
const progress_done = if (windows_process.is_windows) "#" else "\u{2588}";
const progress_left = if (windows_process.is_windows) "-" else "\u{2591}";

//
// The widest line, in columns, written after a result line when the output is not a terminal.
//
const plain_columns_max = 1000;

//
// What starts each line of a job's output the lanes view shows.
//
const tail_indent = "    ";

//
// The size the lanes view assumes when the terminal's size cannot be read.
//
pub const terminal_size_default: TerminalSize = .{
    .columns = 80,
    .rows = 24,
};

//
// How a run shows its output.
//
pub const ViewSettings = struct {
    //
    // The lanes view or the full view.
    //
    mode: OutputMode,
    //
    // How many lines of each running job's output the lanes view shows.
    //
    lines: u32,
    //
    // Whether smk's output is a terminal, which the lanes view redraws in place.
    //
    is_terminal: bool,
    //
    // Whether results, the spinners and the status line are in colour.
    //
    style: report.Style = .plain,
    //
    // The terminal's size, or null to read it from standard output before each redraw, so the
    // view follows the window as it is resized.
    //
    terminal_size: ?TerminalSize = null,
};

//
// A terminal's size in character cells.
//
pub const TerminalSize = struct {
    //
    // How many characters fit on a line.
    //
    columns: u32,
    //
    // How many lines fit on the screen.
    //
    rows: u32,
};

//
// How the lanes view fits its blocks on the screen.
//
pub const Layout = struct {
    //
    // How many lanes get a block. The rest are counted on one line below the blocks.
    //
    lanes_shown: u32,
    //
    // How many lines of output each block shows.
    //
    lines_per_lane: u32,
};

//
// What the view keeps about one lane.
//
pub const LaneView = struct {
    //
    // The view the lane belongs to.
    //
    view: *LiveView,
    //
    // The lane's number, from 1 to the lane count.
    //
    lane: u32,
    //
    // The label of the job in the lane, while one is.
    //
    label: []const u8 = "",
    //
    // When the job in the lane started, for the time shown beside its label.
    //
    started_ms: i64 = 0,
    //
    // Whether a job is in the lane.
    //
    is_busy: bool = false,
    //
    // The latest output of the job in the lane, for the lanes view.
    //
    tail: []u8,
    //
    // How many bytes of `tail` hold output.
    //
    tail_len: usize = 0,
    //
    // The start of a line the full view has not yet seen the end of.
    //
    partial: []u8,
    //
    // How many bytes of `partial` hold output.
    //
    partial_len: usize = 0,
    //
    // The writer a job's output is copied to, which passes it to the view for this lane.
    //
    writer: Writer = .{
        .vtable = &.{
            .drain = drain,
        },
        .buffer = &.{},
    },
};

//
// The view of a whole run, shared by its phases.
//
pub const LiveView = struct {
    //
    // smk's standard output.
    //
    out: *Writer,
    //
    // How the run shows its output.
    //
    settings: ViewSettings,
    //
    // One entry per lane, lane 1 first.
    //
    lanes: []LaneView,
    //
    // Where each write to `out` is put together first, so the terminal gets a whole redraw at
    // once and never shows half of one.
    //
    frame: Writer.Allocating,
    //
    // Where a result line is put together before it goes into `frame`.
    //
    result_line: Writer.Allocating,
    //
    // Where a line of the lanes view is put together before it is cut to the terminal's width.
    //
    scratch: Writer.Allocating,
    //
    // How many lines the lanes view has on the screen, which the next redraw moves up over.
    //
    drawn_rows: u32 = 0,
    //
    // Whether a lane changed since the last redraw.
    //
    is_dirty: bool = false,
    //
    // When the lanes view was last redrawn.
    //
    drawn_ms: i64 = 0,
    //
    // How many jobs the phase that is running has.
    //
    job_count: usize = 0,
    //
    // How many of them have finished.
    //
    finished_count: usize = 0,
    //
    // How many of those did not pass.
    //
    not_passed_count: usize = 0,
};

//
// Makes the view for a run with `lane_count` lanes. Lanes come from `arena`; the buffers each
// redraw reuses come from `gpa` and are freed by deinit.
//
pub fn init(
    arena: Allocator,
    gpa: Allocator,
    out: *Writer,
    settings: ViewSettings,
    lane_count: u32,
) Allocator.Error!*LiveView {
    assert(lane_count >= 1);
    assert(settings.lines >= 1);
    assert(settings.lines <= options_module.output_lines_max);
    const view = try arena.create(LiveView);
    view.* = .{
        .out = out,
        .settings = settings,
        .lanes = try arena.alloc(LaneView, lane_count),
        .frame = .init(gpa),
        .result_line = .init(gpa),
        .scratch = .init(gpa),
    };
    const tail_bytes = @max(tail_bytes_min, settings.lines * tail_bytes_per_line);
    for (view.lanes, 1..) |*lane_view, lane| {
        lane_view.* = .{
            .view = view,
            .lane = @intCast(lane),
            .tail = try arena.alloc(u8, tail_bytes),
            .partial = try arena.alloc(u8, line_bytes_max),
        };
    }
    return view;
}

//
// Frees the buffers the view's redraws reuse.
//
pub fn deinit(view: *LiveView) void {
    view.frame.deinit();
    view.result_line.deinit();
    view.scratch.deinit();
}

//
// Returns the writer the output of the job in `lane` is copied to.
//
pub fn lane_writer(view: *LiveView, lane: u32) *Writer {
    return &lane_of(view, lane).writer;
}

//
// Starts counting the jobs of a new phase, for the lanes view's status line.
//
pub fn begin_phase(view: *LiveView, job_count: usize) void {
    view.job_count = job_count;
    view.finished_count = 0;
    view.not_passed_count = 0;
}

//
// Records that the job labelled `label` started in `lane` at `now_ms`. The full view prints a line
// naming it, as its output follows.
//
pub fn start_job(view: *LiveView, lane: u32, label: []const u8, now_ms: i64) Writer.Error!void {
    assert(label.len > 0);
    const lane_view = lane_of(view, lane);
    assert(!lane_view.is_busy);
    lane_view.* = .{
        .view = view,
        .lane = lane,
        .label = label,
        .started_ms = now_ms,
        .is_busy = true,
        .tail = lane_view.tail,
        .partial = lane_view.partial,
    };
    view.is_dirty = true;
    if (view.settings.mode == .full) {
        try report.write_colored(view.out, view.settings.style, report.color_cyan, "RUNNING  ");
        try view.out.print(" {s} (lane {d})\n", .{ label, lane });
    }
}

//
// Records that `job`, which ran in its lane, has finished, and prints its result line: above the
// lanes view's blocks on a terminal, followed by its last lines of output elsewhere, and after the
// end of its output in the full view.
//
pub fn finish_job(view: *LiveView, job: *const lane_scheduler.Job, now_ms: i64) !void {
    const lane_view = lane_of(view, job.lane);
    assert(lane_view.is_busy);
    view.finished_count += 1;
    if (job.outcome != .passed) {
        view.not_passed_count += 1;
    }

    view.result_line.clearRetainingCapacity();
    try report.write_result_line(&view.result_line.writer, job, view.settings.style);
    const result_line = view.result_line.written();

    switch (view.settings.mode) {
        .full => {
            if (lane_view.partial_len > 0) {
                view.frame.clearRetainingCapacity();
                try write_full_line(lane_view, "");
                try view.out.writeAll(view.frame.written());
            }
            try view.out.writeAll(result_line);
        },
        .lanes => {
            if (view.settings.is_terminal) {
                lane_view.is_busy = false;
                try draw(view, now_ms, result_line);
            } else {
                view.frame.clearRetainingCapacity();
                const frame = &view.frame.writer;
                try frame.writeAll(result_line);
                _ = try write_tail_lines(frame, lane_view, view.settings.lines, plain_columns_max);
                try view.out.writeAll(view.frame.written());
            }
        },
    }
    lane_view.is_busy = false;
}

//
// Redraws the lanes view on a terminal when a lane has changed and the last redraw is not too
// recent, and every animation_interval_ms while a job is running, so the spinners turn and the
// times shown keep counting.
//
pub fn refresh(view: *LiveView, now_ms: i64) !void {
    if (!is_redrawn(view)) {
        return;
    }
    const since_ms = now_ms - view.drawn_ms;
    const is_change_due = view.is_dirty and since_ms >= redraw_interval_ms;
    const is_animation_due = is_any_busy(view) and since_ms >= animation_interval_ms;
    if (is_change_due or is_animation_due) {
        try draw(view, now_ms, "");
    }
}

//
// Reports whether a job is running in any lane.
//
fn is_any_busy(view: *const LiveView) bool {
    for (view.lanes) |lane_view| {
        if (lane_view.is_busy) {
            return true;
        }
    }
    return false;
}

//
// Ends a phase: frees every lane, which a phase stopped by an error leaves busy, puts out the
// full view's unfinished lines and takes the lanes view's blocks off the screen, so what smk
// prints next follows the result lines.
//
pub fn end_phase(view: *LiveView) Writer.Error!void {
    view.frame.clearRetainingCapacity();
    try write_erase(&view.frame.writer, view.drawn_rows);
    view.drawn_rows = 0;
    for (view.lanes) |*lane_view| {
        if (lane_view.partial_len > 0) {
            try write_full_line(lane_view, "");
        }
        lane_view.is_busy = false;
    }
    try view.out.writeAll(view.frame.written());
}

//
// Reports whether the view is redrawn in place: the lanes view on a terminal.
//
fn is_redrawn(view: *const LiveView) bool {
    return view.settings.mode == .lanes and view.settings.is_terminal;
}

//
// Returns the entry for `lane`.
//
fn lane_of(view: *LiveView, lane: u32) *LaneView {
    assert(lane >= 1);
    assert(lane <= view.lanes.len);
    return &view.lanes[lane - 1];
}

//
// Takes the bytes a job wrote to its lane's writer, the last slice of `data` `splat` times.
//
fn drain(writer: *Writer, data: []const []const u8, splat: usize) Writer.Error!usize {
    const lane_view: *LaneView = @alignCast(@fieldParentPtr("writer", writer));
    assert(data.len > 0);
    for (data[0 .. data.len - 1]) |bytes| {
        feed(lane_view, bytes) catch return error.WriteFailed;
    }
    for (0..splat) |_| {
        feed(lane_view, data[data.len - 1]) catch return error.WriteFailed;
    }
    return Writer.countSplat(data, splat);
}

//
// Passes `bytes` of a job's output to the view: printed line by line in the full view, kept for
// the next redraw in the lanes view.
//
fn feed(lane_view: *LaneView, bytes: []const u8) !void {
    const view = lane_view.view;
    switch (view.settings.mode) {
        .full => {
            view.frame.clearRetainingCapacity();
            try feed_full(lane_view, bytes);
            try view.out.writeAll(view.frame.written());
        },
        .lanes => {
            lane_view.tail_len = append_tail(lane_view.tail, lane_view.tail_len, bytes);
            view.is_dirty = true;
        },
    }
}

//
// Puts each line `bytes` ends into the view's frame with the lane's prefix, holding back the start
// of a line whose end has not arrived. A held line that fills its buffer is put out as it is.
//
fn feed_full(lane_view: *LaneView, bytes: []const u8) !void {
    var rest = bytes;
    while (std.mem.indexOfScalar(u8, rest, '\n')) |newline_index| {
        try write_full_line(lane_view, rest[0..newline_index]);
        rest = rest[newline_index + 1 ..];
    }
    while (rest.len > 0) {
        const room = lane_view.partial.len - lane_view.partial_len;
        const taken = @min(room, rest.len);
        @memcpy(lane_view.partial[lane_view.partial_len..][0..taken], rest[0..taken]);
        lane_view.partial_len += taken;
        rest = rest[taken..];
        if (lane_view.partial_len == lane_view.partial.len) {
            try write_full_line(lane_view, "");
        }
    }
}

//
// Puts one line of the full view into the frame: the lane's prefix, the held start of the line,
// then `line_end`.
//
fn write_full_line(lane_view: *LaneView, line_end: []const u8) Writer.Error!void {
    const frame = &lane_view.view.frame.writer;
    try frame.print("[{d} {s}] ", .{ lane_view.lane, lane_view.label });
    try frame.writeAll(lane_view.partial[0..lane_view.partial_len]);
    try frame.writeAll(line_end);
    try frame.writeAll("\n");
    lane_view.partial_len = 0;
}

//
// Redraws the lanes view: moves up over the blocks on the screen, prints `before`, which holds the
// result lines of jobs that just finished, then the status line and a block for each busy lane.
//
fn draw(view: *LiveView, now_ms: i64, before: []const u8) !void {
    assert(is_redrawn(view));
    view.frame.clearRetainingCapacity();
    const frame = &view.frame.writer;
    try write_erase(frame, view.drawn_rows);
    try frame.writeAll(before);

    const size = view.settings.terminal_size orelse read_terminal_size();
    const columns = size.columns -| 1;
    var busy_count: u32 = 0;
    for (view.lanes) |lane_view| {
        if (lane_view.is_busy) {
            busy_count += 1;
        }
    }
    const layout = plan_layout(busy_count, view.settings.lines, size.rows);

    var rows: u32 = 0;
    const style = view.settings.style;
    const scratch = &view.scratch.writer;
    view.scratch.clearRetainingCapacity();
    try scratch.writeAll("smk: ");
    try write_progress_bar(scratch, view.finished_count, view.job_count);
    try scratch.print(" {d} of {d} finished, {d} running, {d} failed.", .{
        view.finished_count,
        view.job_count,
        busy_count,
        view.not_passed_count,
    });
    const status_color = if (view.not_passed_count > 0) report.color_red else report.color_bold;
    try report.write_color_start(frame, style, status_color);
    try write_display_line(frame, view.scratch.written(), columns);
    try report.write_color_end(frame, style);
    try frame.writeAll("\n");
    rows += 1;

    var shown_count: u32 = 0;
    for (view.lanes) |*lane_view| {
        if (!lane_view.is_busy or shown_count == layout.lanes_shown) {
            continue;
        }
        shown_count += 1;
        const tenths = @divFloor(@max(now_ms - lane_view.started_ms, 0), 100);
        view.scratch.clearRetainingCapacity();
        try scratch.print("[{d}] {s} {s} ({d}.{d}s)", .{
            lane_view.lane,
            spinner_frame(now_ms, lane_view.lane),
            lane_view.label,
            @divFloor(tenths, 10),
            @mod(tenths, 10),
        });
        try report.write_color_start(frame, style, report.color_cyan);
        try write_display_line(frame, view.scratch.written(), columns);
        try report.write_color_end(frame, style);
        try frame.writeAll("\n");
        rows += 1;
        rows += try write_tail_lines(frame, lane_view, layout.lines_per_lane, columns);
    }
    if (shown_count < busy_count) {
        try frame.print("... and {d} more running.\n", .{busy_count - shown_count});
        rows += 1;
    }

    view.drawn_rows = rows;
    view.drawn_ms = now_ms;
    view.is_dirty = false;
    try view.out.writeAll(view.frame.written());
}

//
// Returns the spinner frame shown at `now_ms` beside the job in `lane`. Each lane starts at a
// different frame, so the spinners turn out of step and each one is seen to move.
//
pub fn spinner_frame(now_ms: i64, lane: u32) []const u8 {
    const step: u64 = @intCast(@divFloor(@max(now_ms, 0), animation_interval_ms));
    return spinner_frames[(step + lane) % spinner_frames.len];
}

//
// Writes a bar progress_bar_width characters wide, filled in the share of `job_count` jobs that
// `finished_count` makes, such as `[#####---------------]` for a quarter.
//
pub fn write_progress_bar(
    writer: *Writer,
    finished_count: usize,
    job_count: usize,
) Writer.Error!void {
    assert(finished_count <= job_count);
    var filled: usize = progress_bar_width;
    if (job_count > 0) {
        filled = finished_count * progress_bar_width / job_count;
    }
    try writer.writeAll("[");
    for (0..progress_bar_width) |position| {
        try writer.writeAll(if (position < filled) progress_done else progress_left);
    }
    try writer.writeAll("]");
}

//
// Writes the last `count` lines of the lane's output, indented and cut to `columns`, and returns
// how many it wrote.
//
fn write_tail_lines(
    writer: *Writer,
    lane_view: *const LaneView,
    count: u32,
    columns: u32,
) Writer.Error!u32 {
    assert(count <= options_module.output_lines_max);
    var lines_buffer: [options_module.output_lines_max][]const u8 = undefined;
    const lines = last_lines(lane_view.tail[0..lane_view.tail_len], lines_buffer[0..count]);
    for (lines) |line| {
        try writer.writeAll(tail_indent);
        try write_display_line(writer, line, columns -| @as(u32, tail_indent.len));
        try writer.writeAll("\n");
    }
    return @intCast(lines.len);
}

//
// Writes the terminal codes that move the cursor up `rows` lines, to the start of the lanes
// view's blocks, and clear the screen below it. Writes no codes when the view has no lines.
//
pub fn write_erase(writer: *Writer, rows: u32) Writer.Error!void {
    if (rows > 0) {
        try writer.print("\x1b[{d}F\x1b[J", .{rows});
    }
}

//
// Decides how the lanes view fits `busy_count` blocks of `wanted_lines` lines each, plus a header
// line each and the status line, on a screen of `rows` lines. Fewer lines per block come before
// fewer blocks; with more busy lanes than fit, the rest are counted on one line.
//
pub fn plan_layout(busy_count: u32, wanted_lines: u32, rows: u32) Layout {
    //
    // One row holds the status line and one is left for the cursor, so the screen never scrolls
    // while the view is drawn.
    //
    const available = rows -| 2;
    if (busy_count == 0) {
        return .{ .lanes_shown = 0, .lines_per_lane = 0 };
    }
    if (busy_count * (wanted_lines + 1) <= available) {
        return .{ .lanes_shown = busy_count, .lines_per_lane = wanted_lines };
    }
    if (busy_count <= available) {
        return .{
            .lanes_shown = busy_count,
            .lines_per_lane = (available - busy_count) / busy_count,
        };
    }
    return .{ .lanes_shown = available -| 1, .lines_per_lane = 0 };
}

//
// Appends `bytes` to `tail`, which holds `tail_len` bytes, dropping the oldest bytes when it is
// full, and returns how many bytes it holds afterwards.
//
pub fn append_tail(tail: []u8, tail_len: usize, bytes: []const u8) usize {
    assert(tail_len <= tail.len);
    if (bytes.len >= tail.len) {
        @memcpy(tail, bytes[bytes.len - tail.len ..]);
        return tail.len;
    }
    const kept = @min(tail_len, tail.len - bytes.len);
    std.mem.copyForwards(u8, tail[0..kept], tail[tail_len - kept .. tail_len]);
    @memcpy(tail[kept..][0..bytes.len], bytes);
    return kept + bytes.len;
}

//
// Returns up to `lines_buffer.len` of the last lines of `text`, oldest first, in `lines_buffer`.
// A newline at the end of `text` ends its last line; text after the last newline is a line still
// being written.
//
pub fn last_lines(text: []const u8, lines_buffer: [][]const u8) [][]const u8 {
    if (text.len == 0 or lines_buffer.len == 0) {
        return lines_buffer[0..0];
    }
    var end = text.len;
    if (text[end - 1] == '\n') {
        end -= 1;
    }
    var count: usize = 0;
    while (count < lines_buffer.len) {
        var start: usize = 0;
        if (std.mem.lastIndexOfScalar(u8, text[0..end], '\n')) |newline_index| {
            start = newline_index + 1;
        }
        lines_buffer[count] = text[start..end];
        count += 1;
        if (start == 0) {
            break;
        }
        end = start - 1;
    }
    std.mem.reverse([]const u8, lines_buffer[0..count]);
    return lines_buffer[0..count];
}

//
// Writes `line` as the lanes view shows it: only what follows its last carriage return, as a
// terminal would show a line a progress bar rewrites, with terminal codes and other control
// characters taken out, tabs as spaces, and cut to `columns` characters so it never wraps.
//
pub fn write_display_line(writer: *Writer, line: []const u8, columns: u32) Writer.Error!void {
    var text = std.mem.trimEnd(u8, line, "\r");
    if (std.mem.lastIndexOfScalar(u8, text, '\r')) |return_index| {
        text = text[return_index + 1 ..];
    }
    var column_count: u32 = 0;
    var index: usize = 0;
    while (index < text.len) {
        var byte = text[index];
        if (byte == 0x1b) {
            index = skip_escape(text, index);
            continue;
        }
        index += 1;
        if (byte == '\t') {
            byte = ' ';
        }
        if (byte < 0x20 or byte == 0x7f) {
            continue;
        }
        //
        // The bytes after the first of a UTF-8 character take no column of their own.
        //
        const is_continuation = byte & 0xc0 == 0x80;
        if (!is_continuation) {
            if (column_count == columns) {
                break;
            }
            column_count += 1;
        }
        try writer.writeByte(byte);
    }
}

//
// Returns the index just past the terminal code that starts with the escape at `index` in
// `text`: a control sequence (`ESC [` up to its final byte), an operating system command
// (`ESC ]` up to a bell or `ESC \`) or an escape and the one character after it.
//
pub fn skip_escape(text: []const u8, index: usize) usize {
    assert(text[index] == 0x1b);
    if (index + 1 == text.len) {
        return text.len;
    }
    var end = index + 2;
    switch (text[index + 1]) {
        '[' => {
            while (end < text.len and (text[end] < 0x40 or text[end] > 0x7e)) {
                end += 1;
            }
            return @min(end + 1, text.len);
        },
        ']' => {
            while (end < text.len) {
                if (text[end] == 0x07) {
                    return end + 1;
                }
                if (text[end] == 0x1b) {
                    return @min(end + 2, text.len);
                }
                end += 1;
            }
            return text.len;
        },
        else => return end,
    }
}

//
// Reads the size of the terminal on standard output, or returns terminal_size_default when it
// cannot, as for the pipe mintty gives a program on Windows.
//
fn read_terminal_size() TerminalSize {
    if (windows_process.is_windows) {
        const console = windows_process.console_size() orelse return terminal_size_default;
        return .{
            .columns = console.columns,
            .rows = console.rows,
        };
    }
    var size: std.posix.winsize = .{ .row = 0, .col = 0, .xpixel = 0, .ypixel = 0 };
    const result = std.c.ioctl(std.posix.STDOUT_FILENO, std.c.T.IOCGWINSZ, &size);
    return terminal_size_of(result, size);
}

//
// Returns the size an ioctl that returned `result` read, or terminal_size_default when it failed
// or read a size of zero, as a terminal emulator that has not set its size yet gives.
//
pub fn terminal_size_of(result: c_int, size: std.posix.winsize) TerminalSize {
    if (result != 0 or size.col == 0 or size.row == 0) {
        return terminal_size_default;
    }
    return .{
        .columns = size.col,
        .rows = size.row,
    };
}

test {
    _ = @import("live-view.test.zig");
}
