//
// What happens to a job between its main process exiting and its result: the processes it left
// running get a moment to end, are killed if they do not, and the rest of its output is copied.
// The lane runner keeps running through all of it, so other jobs' output, timeouts and Ctrl-C are
// handled while a job settles. This file decides each step; the lane runner looks at the processes,
// kills them and copies output.
//

const std = @import("std");
const lane_scheduler = @import("lane-scheduler.zig");

const assert = std.debug.assert;

//
// How long, in milliseconds, a job that ended by itself has for the processes it stopped to finish
// exiting before smk counts them as left running. A test's `trap 'kill $pid' EXIT` sends the
// signal and exits at once, and the process it signalled needs a moment to end. The same time is
// given to killed processes to die before smk counts them as ones it could not kill.
//
pub const leftover_grace_ms = 500;

//
// How long, in milliseconds, without output ends the copying of a settled job's output. Output
// still in the pipe arrives at once, so a quarter of a second is long enough to collect it.
//
pub const drain_quiet_ms = 250;

//
// The longest, in milliseconds, smk copies a settled job's output, so a process smk could not
// find or kill that keeps writing cannot keep the job from ending.
//
pub const drain_total_ms = 2000;

//
// Where a settling job is.
//
pub const Stage = enum {
    //
    // Its leftover processes have until `deadline_ms` to end by themselves.
    //
    grace,
    //
    // Its leftover processes were killed and have until `deadline_ms` to die.
    //
    confirming,
    //
    // Its leftovers are dealt with, and the rest of its output is being copied.
    //
    draining,
    //
    // Everything is done and the job's result can be recorded.
    //
    done,
};

//
// What the lane runner must do for a settling job after a step.
//
pub const Action = enum {
    //
    // Nothing yet: look again on the next pass of the loop.
    //
    none,
    //
    // Kill every process the job left running.
    //
    kill,
};

//
// A job whose main process has exited.
//
pub const Settling = struct {
    //
    // How its main process ended.
    //
    exit_status: lane_scheduler.ExitStatus,
    //
    // Whether it ended by itself, rather than after smk sent it SIGTERM. Only a job that ended by
    // itself is failed for leaving processes running: a stopped one may still have processes on
    // their way out.
    //
    is_ended_by_itself: bool,
    //
    // Where it is.
    //
    stage: Stage,
    //
    // When the grace or confirming stage ends.
    //
    deadline_ms: i64 = 0,
    //
    // Whether it left processes running that it should have stopped.
    //
    has_leftover: bool = false,
    //
    // Whether a process it left survived the kill.
    //
    is_unkillable: bool = false,
    //
    // When copying the rest of its output began.
    //
    drain_started_ms: i64 = 0,
    //
    // When output last arrived, or copying began if none has since.
    //
    last_output_ms: i64 = 0,
    //
    // How many reads of output the job had when output last arrived.
    //
    read_count: u64 = 0,
    //
    // Whether copying stopped while a process was still writing.
    //
    is_output_cut_short: bool = false,
};

//
// Starts settling a job whose main process exited at `now_ms`. `is_leftover_checked` is false for
// a job allowed to leave processes running, which goes straight to copying its output.
//
// A job that ended by itself gives its leftovers leftover_grace_ms. A job smk sent SIGTERM keeps
// the rest of the grace period SIGTERM began, so a process its EXIT trap started to clean up has
// until then to finish.
//
pub fn begin(
    exit_status: lane_scheduler.ExitStatus,
    start: lane_scheduler.SettleStart,
    is_leftover_checked: bool,
    read_count: u64,
    now_ms: i64,
) Settling {
    var settling: Settling = .{
        .exit_status = exit_status,
        .is_ended_by_itself = start.is_ended_by_itself,
        .stage = .grace,
        .deadline_ms = start.kill_ms orelse now_ms,
    };
    if (start.is_ended_by_itself) {
        settling.deadline_ms = now_ms + leftover_grace_ms;
    }
    if (!is_leftover_checked) {
        start_draining(&settling, read_count, now_ms);
    }
    return settling;
}

//
// Moves a job in the grace or confirming stage on, given whether a process it left is alive at
// `now_ms`, and returns what the lane runner must do. Stopping the run leaves the grace period as
// it is, so a test that ended by itself as Ctrl-C arrived keeps the result it earned.
//
pub fn check_leftovers(
    settling: *Settling,
    is_leftover_alive: bool,
    read_count: u64,
    now_ms: i64,
) Action {
    assert(settling.stage == .grace or settling.stage == .confirming);
    if (!is_leftover_alive) {
        start_draining(settling, read_count, now_ms);
        return .none;
    }
    if (settling.stage == .grace) {
        if (now_ms < settling.deadline_ms) {
            return .none;
        }
        settling.has_leftover = settling.is_ended_by_itself;
        settling.stage = .confirming;
        settling.deadline_ms = now_ms + leftover_grace_ms;
        return .kill;
    }
    if (now_ms >= settling.deadline_ms) {
        settling.is_unkillable = true;
        start_draining(settling, read_count, now_ms);
    }
    return .none;
}

//
// Moves a job in the draining stage on, given how many reads of its output there have been and
// whether its output has ended, so every writer has closed the pipe.
//
pub fn check_output(
    settling: *Settling,
    read_count: u64,
    is_output_ended: bool,
    now_ms: i64,
) void {
    assert(settling.stage == .draining);
    assert(read_count >= settling.read_count);
    if (is_output_ended) {
        settling.stage = .done;
        return;
    }
    if (read_count != settling.read_count) {
        settling.read_count = read_count;
        settling.last_output_ms = now_ms;
    }
    const is_quiet = now_ms - settling.last_output_ms >= drain_quiet_ms;
    if (is_quiet) {
        settling.stage = .done;
        return;
    }
    if (now_ms - settling.drain_started_ms >= drain_total_ms) {
        settling.is_output_cut_short = true;
        settling.stage = .done;
    }
}

//
// Starts copying the rest of a job's output at `now_ms`.
//
fn start_draining(settling: *Settling, read_count: u64, now_ms: i64) void {
    settling.stage = .draining;
    settling.drain_started_ms = now_ms;
    settling.last_output_ms = now_ms;
    settling.read_count = read_count;
}

test {
    _ = @import("test-grace-period.test.zig");
}
