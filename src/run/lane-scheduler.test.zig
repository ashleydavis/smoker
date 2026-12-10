//
// Tests lane-scheduler.zig: drives schedulers through their decisions with made-up times and
// checks lane limits, lane numbers, timeouts, the grace period, `--fail-fast`, interrupts and the
// outcomes.
//

const std = @import("std");
const lane_scheduler = @import("lane-scheduler.zig");

const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

//
// Builds `count` waiting jobs with a timeout of `timeout_ms`, in `buffer`.
//
fn make_jobs(buffer: []lane_scheduler.Job, timeout_ms: i64) []lane_scheduler.Job {
    for (buffer) |*job| {
        job.* = .{
            .label = "t",
            .test_name = "t",
            .timeout_ms = timeout_ms,
        };
    }
    return buffer;
}

//
// Starts every job the scheduler allows at `now_ms` and returns how many started.
//
fn start_all_allowed(scheduler: *lane_scheduler.Scheduler, now_ms: i64) u32 {
    var started: u32 = 0;
    while (lane_scheduler.next_job_to_start(scheduler)) |job_index| {
        lane_scheduler.mark_started(scheduler, job_index, now_ms);
        started += 1;
    }
    return started;
}

//
// No more jobs run at once than there are lanes, and a finished job frees its lane for the next.
//
test "jobs start up to the lane count and reuse freed lanes" {
    var buffer: [5]lane_scheduler.Job = undefined;
    var scheduler: lane_scheduler.Scheduler = .{
        .jobs = make_jobs(&buffer, 1000),
        .lanes = 2,
        .is_fail_fast = false,
    };

    try expectEqual(@as(u32, 2), start_all_allowed(&scheduler, 0));
    try expectEqual(@as(u32, 1), scheduler.jobs[0].lane);
    try expectEqual(@as(u32, 2), scheduler.jobs[1].lane);
    try expectEqual(@as(u32, 2), lane_scheduler.active_count(&scheduler));

    lane_scheduler.record_exit(&scheduler, 0, .{ .exited = 0 }, false, 10);
    try expectEqual(@as(u32, 1), start_all_allowed(&scheduler, 10));
    try expectEqual(@as(u32, 1), scheduler.jobs[2].lane);
    try expect(!lane_scheduler.is_done(&scheduler));
}

//
// A clean exit passes; a non-zero exit, a signal and a leftover process each fail.
//
test "record_exit decides the outcome" {
    var buffer: [4]lane_scheduler.Job = undefined;
    var scheduler: lane_scheduler.Scheduler = .{
        .jobs = make_jobs(&buffer, 1000),
        .lanes = 4,
        .is_fail_fast = false,
    };
    _ = start_all_allowed(&scheduler, 100);

    lane_scheduler.record_exit(&scheduler, 0, .{ .exited = 0 }, false, 350);
    lane_scheduler.record_exit(&scheduler, 1, .{ .exited = 3 }, false, 350);
    lane_scheduler.record_exit(&scheduler, 2, .{ .signaled = 9 }, false, 350);
    lane_scheduler.record_exit(&scheduler, 3, .{ .exited = 0 }, true, 350);

    try expectEqual(lane_scheduler.Outcome.passed, scheduler.jobs[0].outcome);
    try expectEqual(lane_scheduler.Outcome.failed, scheduler.jobs[1].outcome);
    try expectEqual(lane_scheduler.Outcome.failed, scheduler.jobs[2].outcome);
    try expectEqual(lane_scheduler.Outcome.failed, scheduler.jobs[3].outcome);
    try expectEqual(@as(i64, 250), scheduler.jobs[0].duration_ms);
    try expect(scheduler.jobs[3].has_leftover);
    try expect(lane_scheduler.is_done(&scheduler));

    lane_scheduler.close_scheduler(&scheduler);
    const counts = lane_scheduler.count_outcomes(&scheduler);
    try expectEqual(@as(u32, 1), counts.passed);
    try expectEqual(@as(u32, 3), counts.failed);
    try expect(!lane_scheduler.is_all_passed(&scheduler));
}

//
// A job past its deadline gets SIGTERM and is timed out; if it is still running when the grace
// period ends it gets SIGKILL once; its outcome stays timed out when it exits.
//
test "a job past its deadline is terminated then killed" {
    var buffer: [1]lane_scheduler.Job = undefined;
    var scheduler: lane_scheduler.Scheduler = .{
        .jobs = make_jobs(&buffer, 1000),
        .lanes = 1,
        .is_fail_fast = false,
    };
    var actions: [1]lane_scheduler.SignalAction = undefined;
    _ = start_all_allowed(&scheduler, 0);

    try expectEqual(@as(usize, 0), lane_scheduler.plan_signals(&scheduler, 999, &actions).len);

    const terminate = lane_scheduler.plan_signals(&scheduler, 1000, &actions);
    try expectEqual(@as(usize, 1), terminate.len);
    try expectEqual(lane_scheduler.Signal.terminate, terminate[0].signal);
    try expectEqual(lane_scheduler.Outcome.timed_out, scheduler.jobs[0].outcome);

    const too_early = 1000 + lane_scheduler.grace_ms - 1;
    const early_actions = lane_scheduler.plan_signals(&scheduler, too_early, &actions);
    try expectEqual(@as(usize, 0), early_actions.len);

    const kill = lane_scheduler.plan_signals(&scheduler, 1000 + lane_scheduler.grace_ms, &actions);
    try expectEqual(@as(usize, 1), kill.len);
    try expectEqual(lane_scheduler.Signal.kill, kill[0].signal);
    try expectEqual(@as(usize, 0), lane_scheduler.plan_signals(&scheduler, 99_999, &actions).len);

    lane_scheduler.record_exit(&scheduler, 0, .{ .signaled = 9 }, false, 12_000);
    try expectEqual(lane_scheduler.Outcome.timed_out, scheduler.jobs[0].outcome);
    lane_scheduler.close_scheduler(&scheduler);
    try expectEqual(@as(u32, 1), lane_scheduler.count_outcomes(&scheduler).timed_out);
}

//
// Under `--fail-fast` the first failure stops new starts, the running jobs are stopped and the
// waiting ones are never run.
//
test "fail-fast stops the run after the first failure" {
    var buffer: [4]lane_scheduler.Job = undefined;
    var scheduler: lane_scheduler.Scheduler = .{
        .jobs = make_jobs(&buffer, 1000),
        .lanes = 2,
        .is_fail_fast = true,
    };
    var actions: [4]lane_scheduler.SignalAction = undefined;
    _ = start_all_allowed(&scheduler, 0);

    lane_scheduler.record_exit(&scheduler, 0, .{ .exited = 1 }, false, 5);
    try expectEqual(lane_scheduler.StopReason.failure, scheduler.stop_reason);
    try expectEqual(@as(?u32, null), lane_scheduler.next_job_to_start(&scheduler));

    const stop = lane_scheduler.plan_signals(&scheduler, 6, &actions);
    try expectEqual(@as(usize, 1), stop.len);
    try expectEqual(@as(u32, 1), stop[0].job_index);
    try expectEqual(lane_scheduler.Outcome.stopped, scheduler.jobs[1].outcome);
    try expect(!lane_scheduler.is_done(&scheduler));

    lane_scheduler.record_exit(&scheduler, 1, .{ .signaled = 15 }, false, 7);
    try expect(lane_scheduler.is_done(&scheduler));
    lane_scheduler.close_scheduler(&scheduler);
    const counts = lane_scheduler.count_outcomes(&scheduler);
    try expectEqual(@as(u32, 1), counts.failed);
    try expectEqual(@as(u32, 1), counts.stopped);
    try expectEqual(@as(u32, 2), counts.not_run);
}

//
// A timed out job triggers `--fail-fast` as soon as it times out, so no test starts while it uses
// its grace period.
//
test "a timeout triggers fail-fast" {
    var buffer: [2]lane_scheduler.Job = undefined;
    var scheduler: lane_scheduler.Scheduler = .{
        .jobs = make_jobs(&buffer, 10),
        .lanes = 1,
        .is_fail_fast = true,
    };
    var actions: [2]lane_scheduler.SignalAction = undefined;
    _ = start_all_allowed(&scheduler, 0);
    _ = lane_scheduler.plan_signals(&scheduler, 10, &actions);
    try expectEqual(lane_scheduler.StopReason.failure, scheduler.stop_reason);
    try expectEqual(@as(?u32, null), lane_scheduler.next_job_to_start(&scheduler));
    lane_scheduler.record_exit(&scheduler, 0, .{ .signaled = 15 }, false, 11);
    try expectEqual(lane_scheduler.StopReason.failure, scheduler.stop_reason);
    try expect(lane_scheduler.is_done(&scheduler));
}

//
// A job that could not start fails, and under `--fail-fast` stops the run.
//
test "a job that could not start fails" {
    var buffer: [2]lane_scheduler.Job = undefined;
    var scheduler: lane_scheduler.Scheduler = .{
        .jobs = make_jobs(&buffer, 1000),
        .lanes = 1,
        .is_fail_fast = true,
    };
    const job_index = lane_scheduler.next_job_to_start(&scheduler).?;
    lane_scheduler.mark_started(&scheduler, job_index, 0);
    lane_scheduler.record_start_failure(&scheduler, job_index);
    try expectEqual(lane_scheduler.Outcome.failed, scheduler.jobs[0].outcome);
    try expectEqual(@as(?lane_scheduler.ExitStatus, null), scheduler.jobs[0].exit_status);
    try expect(lane_scheduler.is_done(&scheduler));
}

//
// A cancelled scheduler runs nothing and every job is not run.
//
test "cancel_scheduler leaves every job not run" {
    var buffer: [2]lane_scheduler.Job = undefined;
    var scheduler: lane_scheduler.Scheduler = .{
        .jobs = make_jobs(&buffer, 1000),
        .lanes = 1,
        .is_fail_fast = false,
    };
    lane_scheduler.cancel_scheduler(&scheduler, .failure);
    lane_scheduler.close_scheduler(&scheduler);
    try expectEqual(@as(u32, 2), lane_scheduler.count_outcomes(&scheduler).not_run);
}

//
// An interrupt stops the running jobs, keeps its reason when a stopped job then fails, and leaves
// the waiting jobs not run.
//
test "an interrupt stops the run and keeps its reason" {
    var buffer: [3]lane_scheduler.Job = undefined;
    var scheduler: lane_scheduler.Scheduler = .{
        .jobs = make_jobs(&buffer, 1000),
        .lanes = 2,
        .is_fail_fast = true,
    };
    var actions: [3]lane_scheduler.SignalAction = undefined;
    _ = start_all_allowed(&scheduler, 0);

    lane_scheduler.request_interrupt(&scheduler);
    try expectEqual(@as(usize, 2), lane_scheduler.plan_signals(&scheduler, 1, &actions).len);
    lane_scheduler.record_exit(&scheduler, 0, .{ .exited = 1 }, false, 2);
    lane_scheduler.record_exit(&scheduler, 1, .{ .exited = 1 }, false, 2);
    try expectEqual(lane_scheduler.StopReason.interrupt, scheduler.stop_reason);
    try expect(lane_scheduler.is_done(&scheduler));
    lane_scheduler.close_scheduler(&scheduler);
    const counts = lane_scheduler.count_outcomes(&scheduler);
    try expectEqual(@as(u32, 2), counts.stopped);
    try expectEqual(@as(u32, 1), counts.not_run);
}

//
// Without `--fail-fast` a failure leaves the run going.
//
test "a failure without fail-fast keeps the run going" {
    var buffer: [2]lane_scheduler.Job = undefined;
    var scheduler: lane_scheduler.Scheduler = .{
        .jobs = make_jobs(&buffer, 1000),
        .lanes = 1,
        .is_fail_fast = false,
    };
    _ = start_all_allowed(&scheduler, 0);
    lane_scheduler.record_exit(&scheduler, 0, .{ .exited = 1 }, false, 1);
    try expectEqual(lane_scheduler.StopReason.none, scheduler.stop_reason);
    try expectEqual(@as(?u32, 1), lane_scheduler.next_job_to_start(&scheduler));
}

//
// A scheduler whose every job passed reports it.
//
test "is_all_passed" {
    var buffer: [1]lane_scheduler.Job = undefined;
    var scheduler: lane_scheduler.Scheduler = .{
        .jobs = make_jobs(&buffer, 1000),
        .lanes = 1,
        .is_fail_fast = false,
    };
    _ = start_all_allowed(&scheduler, 0);
    lane_scheduler.record_exit(&scheduler, 0, .{ .exited = 0 }, false, 1);
    lane_scheduler.close_scheduler(&scheduler);
    try expect(lane_scheduler.is_all_passed(&scheduler));
}

//
// An empty scheduler is done at once.
//
test "an empty scheduler is done" {
    var scheduler: lane_scheduler.Scheduler = .{
        .jobs = &.{},
        .lanes = 1,
        .is_fail_fast = false,
    };
    try expect(lane_scheduler.is_done(&scheduler));
    try expectEqual(@as(?u32, null), lane_scheduler.next_job_to_start(&scheduler));
}

//
// A scheduler with jobs still waiting to start is not done.
//
test "a scheduler with waiting jobs is not done" {
    var buffer: [1]lane_scheduler.Job = undefined;
    var scheduler: lane_scheduler.Scheduler = .{
        .jobs = make_jobs(&buffer, 1000),
        .lanes = 1,
        .is_fail_fast = false,
    };
    try expect(!lane_scheduler.is_done(&scheduler));
}

//
// Copy 1 of a repeated test waits until a lane is free for every copy, so the copies start
// together rather than one of them running alone later.
//
test "repeated copies start together" {
    var buffer: [3]lane_scheduler.Job = undefined;
    var scheduler: lane_scheduler.Scheduler = .{
        .jobs = make_jobs(&buffer, 1000),
        .lanes = 2,
        .is_fail_fast = false,
    };
    scheduler.jobs[1].lanes_needed = 2;
    try expectEqual(@as(?u32, 0), lane_scheduler.next_job_to_start(&scheduler));
    lane_scheduler.mark_started(&scheduler, 0, 0);
    try expectEqual(@as(?u32, null), lane_scheduler.next_job_to_start(&scheduler));

    lane_scheduler.record_exit(&scheduler, 0, .{ .exited = 0 }, false, 5);
    try expectEqual(@as(?u32, 1), lane_scheduler.next_job_to_start(&scheduler));
    lane_scheduler.mark_started(&scheduler, 1, 5);
    try expectEqual(@as(?u32, 2), lane_scheduler.next_job_to_start(&scheduler));
}

//
// A settling job keeps its lane and gets no signals, even past its deadline, and records whether
// it ended by itself.
//
test "a settling job holds its lane and gets no signals" {
    var buffer: [3]lane_scheduler.Job = undefined;
    var scheduler: lane_scheduler.Scheduler = .{
        .jobs = make_jobs(&buffer, 100),
        .lanes = 2,
        .is_fail_fast = false,
    };
    try expectEqual(@as(u32, 2), start_all_allowed(&scheduler, 0));

    const by_itself = lane_scheduler.mark_settling(&scheduler, 0);
    try expect(by_itself.is_ended_by_itself);
    try expectEqual(@as(?i64, null), by_itself.kill_ms);
    try expectEqual(lane_scheduler.JobState.settling, scheduler.jobs[0].state);
    try expectEqual(@as(?u32, null), lane_scheduler.next_job_to_start(&scheduler));

    var actions: [3]lane_scheduler.SignalAction = undefined;
    const planned = lane_scheduler.plan_signals(&scheduler, 200, &actions);
    try expectEqual(@as(usize, 1), planned.len);
    try expectEqual(@as(u32, 1), planned[0].job_index);
    const stopped = lane_scheduler.mark_settling(&scheduler, 1);
    try expect(!stopped.is_ended_by_itself);
    try expectEqual(@as(?i64, 200 + lane_scheduler.grace_ms), stopped.kill_ms);
    try expectEqual(@as(?i64, null), scheduler.jobs[1].kill_ms);

    lane_scheduler.record_exit(&scheduler, 0, .{ .exited = 0 }, false, 250);
    try expectEqual(lane_scheduler.Outcome.passed, scheduler.jobs[0].outcome);
    try expectEqual(@as(u32, 1), start_all_allowed(&scheduler, 250));
    try expectEqual(@as(u32, 1), scheduler.jobs[2].lane);
}
