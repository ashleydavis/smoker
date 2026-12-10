//
// Decides when each job starts, when it is out of time, when it is stopped and what its outcome
// is, so lane-runner.zig only carries out those decisions and the decisions can be tested without
// starting a process.
//
// A job is one copy of one test, or setup.sh, or teardown.sh. Times are milliseconds on a clock
// that only moves forward, passed in by the caller.
//

const std = @import("std");

const assert = std.debug.assert;

//
// How long a job has to exit after SIGTERM before its process group gets SIGKILL. Ten seconds
// lets a test's own `trap ... EXIT` delete what it created outside its directory.
//
pub const grace_ms: i64 = 10_000;

//
// Where a job is in its life.
//
pub const JobState = enum {
    //
    // Not started yet.
    //
    waiting,
    //
    // Started and inside its time.
    //
    running,
    //
    // Sent SIGTERM, because it ran out of time or the run is stopping, and not yet exited.
    //
    stopping,
    //
    // Its main process has exited, and smk is dealing with the processes it left and copying the
    // rest of its output. It still holds its lane and gets no more signals.
    //
    settling,
    //
    // Exited, or never started because the run stopped first.
    //
    finished,
};

//
// What became of a job, for the result line and the summary.
//
pub const Outcome = enum {
    //
    // Not decided yet.
    //
    pending,
    //
    // Exited 0 and left no process running.
    //
    passed,
    //
    // Exited non-zero, was killed by a signal, left a process running or could not start.
    //
    failed,
    //
    // Ran out of time.
    //
    timed_out,
    //
    // Stopped because another job failed under `--fail-fast` or the run was interrupted.
    //
    stopped,
    //
    // Never started, because the run stopped first.
    //
    not_run,
};

//
// How a job's process ended, as waitpid, or on Windows GetExitCodeProcess, reported it.
//
pub const ExitStatus = union(enum) {
    //
    // Exited with this code. A Windows exit code can be larger than a byte.
    //
    exited: u32,
    //
    // Killed by this signal number.
    //
    signaled: u32,
};

//
// Why the run stopped starting jobs.
//
pub const StopReason = enum {
    //
    // The run is going on.
    //
    none,
    //
    // A job failed and the run is `--fail-fast`.
    //
    failure,
    //
    // smk got SIGINT or SIGTERM.
    //
    interrupt,
};

//
// One job and everything decided about it.
//
pub const Job = struct {
    //
    // The name the job is shown under: the test name, with `#N` after it for copy N of a
    // `--repeat` run, or `setup` and `teardown`.
    //
    label: []const u8,
    //
    // The test's directory name, used to build the rerun command. Empty for setup and teardown.
    //
    test_name: []const u8,
    //
    // How long the job may run.
    //
    timeout_ms: i64,
    //
    // How many lanes must be free for the job to start. Copy 1 of a test that `--repeat` runs N
    // times needs N, so the copies, which come straight after it, all start together.
    //
    lanes_needed: u32 = 1,
    //
    // Where the job is in its life.
    //
    state: JobState = .waiting,
    //
    // What became of it.
    //
    outcome: Outcome = .pending,
    //
    // The lane it runs in, from 1 to the lane count, given when it starts.
    //
    lane: u32 = 0,
    //
    // When it started.
    //
    started_ms: i64 = 0,
    //
    // When it runs out of time.
    //
    deadline_ms: i64 = 0,
    //
    // When its process group gets SIGKILL, once it has been sent SIGTERM. Null when no SIGKILL is
    // due.
    //
    kill_ms: ?i64 = null,
    //
    // How its process ended. Null when it never started.
    //
    exit_status: ?ExitStatus = null,
    //
    // Whether processes it started were still running after it exited.
    //
    has_leftover: bool = false,
    //
    // How long it ran.
    //
    duration_ms: i64 = 0,
};

//
// A signal the lane runner must send to a job's process group.
//
pub const SignalAction = struct {
    //
    // The job's index in the scheduler.
    //
    job_index: u32,
    //
    // Which signal.
    //
    signal: Signal,
};

//
// The two signals smk sends to a process group.
//
pub const Signal = enum {
    //
    // SIGTERM: asks the processes to exit, giving them the grace period to clean up.
    //
    terminate,
    //
    // SIGKILL: ends the processes that ignored SIGTERM.
    //
    kill,
};

//
// Every job of one phase of a run and the rules for running them.
//
pub const Scheduler = struct {
    //
    // The jobs, in the order they start.
    //
    jobs: []Job,
    //
    // How many jobs run at once.
    //
    lanes: u32,
    //
    // Whether the first failure stops the run.
    //
    is_fail_fast: bool,
    //
    // Why the run stopped starting jobs, if it has.
    //
    stop_reason: StopReason = .none,
};

//
// Returns the index of the next job to start, or null when every lane is busy, no job is waiting
// or the run is stopping.
//
pub fn next_job_to_start(scheduler: *const Scheduler) ?u32 {
    assert(scheduler.lanes >= 1);
    if (scheduler.stop_reason != .none) {
        return null;
    }
    const free_lanes = scheduler.lanes - active_count(scheduler);
    for (scheduler.jobs, 0..) |job, job_index| {
        if (job.state == .waiting) {
            assert(job.lanes_needed >= 1);
            assert(job.lanes_needed <= scheduler.lanes);
            if (job.lanes_needed > free_lanes) {
                return null;
            }
            return @intCast(job_index);
        }
    }
    return null;
}

//
// Records that a job's process started at `now_ms`, giving it the lowest free lane and its
// deadline.
//
pub fn mark_started(scheduler: *Scheduler, job_index: u32, now_ms: i64) void {
    const job = &scheduler.jobs[job_index];
    assert(job.state == .waiting);
    assert(active_count(scheduler) < scheduler.lanes);

    job.lane = lowest_free_lane(scheduler);
    job.state = .running;
    job.started_ms = now_ms;
    job.deadline_ms = now_ms + job.timeout_ms;
    assert(job.lane >= 1);
}

//
// Records that a job marked started could not start its process, which fails the job at once.
//
pub fn record_start_failure(scheduler: *Scheduler, job_index: u32) void {
    const job = &scheduler.jobs[job_index];
    assert(job.state == .running);

    job.state = .finished;
    job.outcome = .failed;
    stop_after_failure(scheduler);
    assert(job.exit_status == null);
}

//
// Works out which signals are due at `now_ms` and records them as sent, writing them into
// `actions`, which needs room for one per job. Returns the filled part of `actions`.
//
// A running job past its deadline, or any running job once the run is stopping, gets SIGTERM.
// A stopping job still running when its grace period ends gets SIGKILL, once.
//
pub fn plan_signals(scheduler: *Scheduler, now_ms: i64, actions: []SignalAction) []SignalAction {
    assert(actions.len >= scheduler.jobs.len);
    var action_count: usize = 0;

    for (scheduler.jobs, 0..) |*job, job_index| {
        if (job.state == .running) {
            var stop_outcome: ?Outcome = null;
            if (now_ms >= job.deadline_ms) {
                stop_outcome = .timed_out;
            } else {
                if (scheduler.stop_reason != .none) {
                    stop_outcome = .stopped;
                }
            }
            if (stop_outcome) |outcome| {
                job.state = .stopping;
                job.outcome = outcome;
                //
                // A timeout is a failure from the moment it happens, so `--fail-fast` starts no
                // test during the grace period the timed-out test has to exit.
                //
                if (outcome == .timed_out) {
                    stop_after_failure(scheduler);
                }
                job.kill_ms = now_ms + grace_ms;
                actions[action_count] = .{
                    .job_index = @intCast(job_index),
                    .signal = .terminate,
                };
                action_count += 1;
            }
            continue;
        }
        if (job.state == .stopping) {
            if (job.kill_ms) |kill_ms| {
                if (now_ms >= kill_ms) {
                    job.kill_ms = null;
                    actions[action_count] = .{
                        .job_index = @intCast(job_index),
                        .signal = .kill,
                    };
                    action_count += 1;
                }
            }
        }
    }
    assert(action_count <= scheduler.jobs.len);
    return actions[0..action_count];
}

//
// How a job's main process ended, for settling it.
//
pub const SettleStart = struct {
    //
    // Whether it ended by itself, rather than after smk sent it SIGTERM.
    //
    is_ended_by_itself: bool,
    //
    // For a job smk sent SIGTERM, when its grace period ends, or null when it has ended already.
    //
    kill_ms: ?i64,
};

//
// Records that a running or stopping job's main process has exited, and returns how it ended.
// The job gets no more signals: what its leftover processes get is decided as it settles.
//
pub fn mark_settling(scheduler: *Scheduler, job_index: u32) SettleStart {
    const job = &scheduler.jobs[job_index];
    assert(job.state == .running or job.state == .stopping);
    const start: SettleStart = .{
        .is_ended_by_itself = job.state == .running,
        .kill_ms = job.kill_ms,
    };
    job.state = .settling;
    job.kill_ms = null;
    return start;
}

//
// Records that a job's process exited at `now_ms`, deciding its outcome. A job already timed out
// or stopped keeps that outcome; otherwise it passed only if it exited 0 and left no process
// running.
//
pub fn record_exit(
    scheduler: *Scheduler,
    job_index: u32,
    exit_status: ExitStatus,
    has_leftover: bool,
    now_ms: i64,
) void {
    const job = &scheduler.jobs[job_index];
    assert(holds_lane(job.state));
    assert(now_ms >= job.started_ms);

    job.state = .finished;
    job.exit_status = exit_status;
    job.has_leftover = has_leftover;
    job.duration_ms = now_ms - job.started_ms;
    job.kill_ms = null;

    if (job.outcome == .pending) {
        var is_clean_exit = false;
        switch (exit_status) {
            .exited => |code| is_clean_exit = code == 0,
            .signaled => is_clean_exit = false,
        }
        if (is_clean_exit and !has_leftover) {
            job.outcome = .passed;
        } else {
            job.outcome = .failed;
        }
    }
    if (job.outcome == .failed or job.outcome == .timed_out) {
        stop_after_failure(scheduler);
    }
}

//
// Records that smk got SIGINT or SIGTERM, so no more jobs start and the running ones are stopped.
//
pub fn request_interrupt(scheduler: *Scheduler) void {
    scheduler.stop_reason = .interrupt;
    assert(next_job_to_start(scheduler) == null);
}

//
// Stops a scheduler before any of its jobs start, because an earlier phase failed or was
// interrupted, so close_scheduler marks all of its jobs not run.
//
pub fn cancel_scheduler(scheduler: *Scheduler, reason: StopReason) void {
    assert(reason != .none);
    assert(active_count(scheduler) == 0);
    scheduler.stop_reason = reason;
    assert(is_done(scheduler));
}

//
// Reports whether every job that is to run has finished. Call close_scheduler once it has.
//
pub fn is_done(scheduler: *const Scheduler) bool {
    if (active_count(scheduler) > 0) {
        return false;
    }
    if (scheduler.stop_reason != .none) {
        return true;
    }
    for (scheduler.jobs) |job| {
        if (job.state == .waiting) {
            return false;
        }
    }
    return true;
}

//
// Marks every job that never started as not run, once the scheduler is done.
//
pub fn close_scheduler(scheduler: *Scheduler) void {
    assert(is_done(scheduler));
    for (scheduler.jobs) |*job| {
        if (job.state == .waiting) {
            job.state = .finished;
            job.outcome = .not_run;
        }
        assert(job.outcome != .pending);
    }
}

//
// The number of jobs with each outcome, for the summary line.
//
pub const OutcomeCounts = struct {
    //
    // Jobs that passed.
    //
    passed: u32 = 0,
    //
    // Jobs that failed.
    //
    failed: u32 = 0,
    //
    // Jobs that ran out of time.
    //
    timed_out: u32 = 0,
    //
    // Jobs stopped by `--fail-fast` or an interrupt.
    //
    stopped: u32 = 0,
    //
    // Jobs that never started.
    //
    not_run: u32 = 0,
};

//
// Counts the jobs with each outcome, once the scheduler is closed.
//
pub fn count_outcomes(scheduler: *const Scheduler) OutcomeCounts {
    var counts: OutcomeCounts = .{};
    for (scheduler.jobs) |job| {
        assert(job.outcome != .pending);
        switch (job.outcome) {
            .passed => counts.passed += 1,
            .failed => counts.failed += 1,
            .timed_out => counts.timed_out += 1,
            .stopped => counts.stopped += 1,
            .pending, .not_run => counts.not_run += 1,
        }
    }
    const total = counts.passed + counts.failed + counts.timed_out + counts.stopped +
        counts.not_run;
    assert(total == scheduler.jobs.len);
    return counts;
}

//
// Reports whether every job passed.
//
pub fn is_all_passed(scheduler: *const Scheduler) bool {
    const counts = count_outcomes(scheduler);
    return counts.passed == scheduler.jobs.len;
}

//
// Counts the jobs that are running, stopping or settling, each of which holds a lane.
//
pub fn active_count(scheduler: *const Scheduler) u32 {
    var count: u32 = 0;
    for (scheduler.jobs) |job| {
        if (holds_lane(job.state)) {
            count += 1;
        }
    }
    assert(count <= scheduler.jobs.len);
    return count;
}

//
// Finds the lowest lane number no job holds, so lane numbers in the output
// stay between 1 and the lane count.
//
fn lowest_free_lane(scheduler: *const Scheduler) u32 {
    var lane: u32 = 1;
    while (lane < scheduler.lanes) : (lane += 1) {
        if (!is_lane_taken(scheduler, lane)) {
            return lane;
        }
    }
    assert(lane == scheduler.lanes);
    assert(!is_lane_taken(scheduler, lane));
    return lane;
}

//
// Reports whether a job holds `lane`, for lowest_free_lane.
//
fn is_lane_taken(scheduler: *const Scheduler, lane: u32) bool {
    assert(lane >= 1);
    for (scheduler.jobs) |job| {
        if (job.lane == lane and holds_lane(job.state)) {
            return true;
        }
    }
    return false;
}

//
// Reports whether a job in `state` holds a lane: it has started and has not finished.
//
pub fn holds_lane(state: JobState) bool {
    return state == .running or state == .stopping or state == .settling;
}

//
// Stops the run after a failure when it is `--fail-fast`. An interrupt already stopping the run
// keeps its reason, so the exit code still reports the interrupt.
//
fn stop_after_failure(scheduler: *Scheduler) void {
    if (!scheduler.is_fail_fast) {
        return;
    }
    if (scheduler.stop_reason == .none) {
        scheduler.stop_reason = .failure;
    }
    assert(scheduler.stop_reason != .none);
}

test {
    _ = @import("lane-scheduler.test.zig");
}
