//
// Runs one phase of a run (setup.sh, the tests or teardown.sh): starts each job when
// lane-scheduler.zig allows, copies output, sends the signals the scheduler decides on and records
// each exit, until every job has finished.
//

const std = @import("std");
const lane_scheduler = @import("lane-scheduler.zig");
const process_group = @import("../processes/process-group.zig");
const process_scan = @import("../processes/process-scan.zig");
const report = @import("../output/report.zig");
const test_runner_directory = @import("test-runner-directory.zig");
const suite_config = @import("../config/suite-config.zig");
const test_environment = @import("test-environment.zig");
const interrupt = @import("interrupt.zig");
const test_grace_period = @import("test-grace-period.zig");
const live_view = @import("../output/live-view.zig");
const windows_process = @import("../processes/windows-process.zig");

const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Io = std.Io;
const Environ = std.process.Environ;

//
// How long, in milliseconds, each pass of the loop waits for output. Short enough that a result
// line appears within a tenth of a second of a test ending, long enough that smk itself uses
// almost no CPU while tests run.
//
const poll_interval_ms = 50;

//
// How long, in milliseconds, each pass of the loop waits while a job's output has ended and its
// main process has not been reaped yet. A process closes its output as it exits, a moment before
// it can be reaped, so a short wait lets the next test start as soon as the last one ends.
//
const reap_poll_interval_ms = 1;

//
// How long, in milliseconds, after a job's output ends the loop keeps its short wait. A test that
// closes its output and keeps running is then waited for at the usual pace, so smk does not spin.
//
const reap_poll_window_ms = 100;

//
// How often, in milliseconds, smk looks for the processes a settling job left. A look reads every
// process's details, so it is made less often than the loop passes while output pours in.
//
const leftover_check_ms = 20;

//
// The note added to a job's log when a process was still writing its output when smk stopped
// copying it.
//
const output_cut_short_note = std.fmt.comptimePrint(
    "\nsmk: a process was still writing to this job's output {d} seconds after the job " ++
        "ended, so smk stopped copying it.\n",
    .{test_grace_period.drain_total_ms / std.time.ms_per_s},
);

//
// How to start one job.
//
pub const LaunchPlan = union(enum) {
    //
    // setup.sh or teardown.sh: runs in the suite directory and logs to `log_path`.
    //
    script: ScriptLaunch,
    //
    // One copy of one test: runs in a directory of its own made when it starts.
    //
    test_copy: TestCopy,
};

//
// How to start setup.sh or teardown.sh.
//
pub const ScriptLaunch = struct {
    //
    // The script's path.
    //
    script_path: []const u8,
    //
    // The file its output goes to.
    //
    log_path: []const u8,
};

//
// Which copy of which test a job is.
//
pub const TestCopy = struct {
    //
    // The test's directory name in the suite.
    //
    test_name: []const u8,
    //
    // Which copy, from 1 to the run's `--repeat` count.
    //
    copy: u32,
};

//
// What the loop keeps about each job beyond what the scheduler decides.
//
pub const JobRecord = struct {
    //
    // The job's process, once started.
    //
    process: process_group.RunningProcess = undefined,
    //
    // Whether `process` holds a started process.
    //
    is_started: bool = false,
    //
    // Where the job's files are, for the failure report and cleanup.
    //
    directory: []const u8 = "",
    //
    // The directory the job runs in: its own directory for a test, the suite directory for
    // setup.sh and teardown.sh.
    //
    working_dir: []const u8 = "",
    //
    // The job's log.
    //
    log_path: []const u8 = "",
    //
    // The environment entry only this job's processes have, which finds the ones that left its
    // process group: `SMK_TEST_DIR=<dir>` for a test, `SMK_RUN_DIR=<dir>` for setup.sh and
    // teardown.sh, which never run beside a test.
    //
    process_tag: []const u8 = "",
    //
    // Whether the job may leave processes running: setup.sh can start a service every test uses
    // for teardown.sh to stop, and teardown.sh may take a moment to stop it. The sweep at the end
    // of the run deals with what they leave; a test must stop what it starts.
    //
    is_leftover_allowed: bool = false,
    //
    // Whether smk is done with the job's process group: it has been seen with no live process in
    // it, or the job's leftovers are not checked. smk neither looks at nor signals the group after
    // that, because once its processes are gone its id can be given to another process.
    //
    // While any process of the group, even a zombie, exists, the kernel keeps its id from being
    // given to a new process. Linux and macOS hand out pids in turn, so the id comes round again
    // only after every other pid has been used, far longer than the few milliseconds between two
    // looks at the group.
    //
    is_group_ended: bool = false,
    //
    // Where the job is after its main process exited.
    //
    settling: test_grace_period.Settling = undefined,
    //
    // When smk first saw the job's output end while its main process ran, or null before that.
    //
    output_ended_ms: ?i64 = null,
    //
    // When smk next looks for the processes a settling job left.
    //
    next_leftover_check_ms: i64 = 0,
    //
    // Why the job's process could not start, when it could not.
    //
    start_error: ?anyerror = null,
};

//
// What every job of a run shares.
//
pub const LoopContext = struct {
    //
    // The I/O implementation every file and process operation goes through.
    //
    io: Io,
    //
    // Owns everything the loop allocates, freed when smk exits.
    //
    arena: Allocator,
    //
    // For the process scans after each job, whose memory is freed as soon as each scan ends.
    //
    gpa: Allocator,
    //
    // Shows the jobs' output while they run and prints each job's result line.
    //
    view: *live_view.LiveView,
    //
    // Whether SIGINT and SIGTERM stop this phase. teardown.sh runs to the end regardless, so a
    // Ctrl-C never leaves resources it would have deleted.
    //
    is_interruptible: bool,
    //
    // smk's own environment, which every job's environment starts from.
    //
    base_environment: *const Environ.Map,
    //
    // The suite's settings.
    //
    config: *const suite_config.SuiteConfig,
    //
    // The variables every job shares.
    //
    suite_variables: *const test_environment.SuiteVariables,
    //
    // The run's directories.
    //
    test_runner_directory: *const test_runner_directory.TestRunnerDirectory,
    //
    // How many copies of each test the run starts.
    //
    repeat: u32,
    //
    // The run's job object, which every job's own sits inside, on Windows.
    //
    run_job: windows_process.RunJob,
};

//
// Runs every job in `scheduler` to the end, recording each job's files in `records`. `plans` and
// `records` hold one entry per job, in the scheduler's order.
//
// When smk hits an error it cannot carry on from, it kills every job still running, and what they
// left, before passing the error up, so no test outlives smk.
//
pub fn run_scripts(
    context: *const LoopContext,
    scheduler: *lane_scheduler.Scheduler,
    plans: []const LaunchPlan,
    records: []JobRecord,
) !void {
    assert(plans.len == scheduler.jobs.len);
    assert(records.len == scheduler.jobs.len);
    live_view.begin_phase(context.view, scheduler.jobs.len);
    run_jobs(context, scheduler, plans, records) catch |err| {
        stop_every_job(context, scheduler, records);
        live_view.end_phase(context.view) catch {};
        return err;
    };
    try live_view.end_phase(context.view);
    lane_scheduler.close_scheduler(scheduler);
}

//
// The loop run_scripts runs: reaps the jobs that exited, moves settling jobs on, starts jobs, sends
// the signals that are due and copies output, until the scheduler is done.
//
fn run_jobs(
    context: *const LoopContext,
    scheduler: *lane_scheduler.Scheduler,
    plans: []const LaunchPlan,
    records: []JobRecord,
) !void {
    const io = context.io;
    const actions = try context.arena.alloc(lane_scheduler.SignalAction, scheduler.jobs.len);
    const active = try context.arena.alloc(*process_group.RunningProcess, scheduler.lanes);
    const poll_fds = try context.arena.alloc(process_group.PollEntry, scheduler.lanes);

    //
    // The loop ends when the scheduler is done. Every job that starts has a deadline, and the
    // scheduler sends SIGKILL a grace period after it, so every job's main process ends; settling
    // after it has time limits of its own, so every job ends and the loop with it. Exited jobs are
    // reaped before deadlines are checked, so a job that exited in time is never sent SIGTERM as
    // if it had run out of time.
    //
    while (true) {
        if (context.is_interruptible and interrupt.is_interrupt_requested()) {
            if (scheduler.stop_reason != .interrupt) {
                lane_scheduler.request_interrupt(scheduler);
            }
        }
        try reap_exited_jobs(context, scheduler, records);
        try advance_settling_jobs(context, scheduler, records);
        while (lane_scheduler.next_job_to_start(scheduler)) |job_index| {
            try start_job(context, scheduler, plans[job_index], &records[job_index], job_index);
        }

        for (lane_scheduler.plan_signals(scheduler, now_ms(io), actions)) |action| {
            const record = &records[action.job_index];
            assert(record.is_started);
            //
            // Windows has no signal that asks a process to exit, so a job is ended at once.
            //
            if (windows_process.is_windows) {
                _ = try windows_process.terminate_job(record.process.job);
                continue;
            }
            try process_group.signal_group(record.process.pid, action.signal);
            //
            // A test's processes that left its group get SIGTERM with it, so they have the same
            // grace period to stop before smk kills them.
            //
            if (action.signal == .terminate and !record.is_leftover_allowed) {
                try process_scan.signal_matching_processes(io, context.gpa, .{
                    .tag = record.process_tag,
                }, .TERM);
            }
        }
        if (lane_scheduler.is_done(scheduler)) {
            break;
        }

        var active_count: usize = 0;
        var wait_ms: i32 = poll_interval_ms;
        for (scheduler.jobs, records) |job, *record| {
            if (is_active(job.state)) {
                assert(record.is_started);
                active[active_count] = &record.process;
                active_count += 1;
                if (record.process.is_output_ended and record.output_ended_ms == null) {
                    record.output_ended_ms = now_ms(io);
                }
                wait_ms = @min(wait_ms, wait_ms_for(job.state, record.output_ended_ms, now_ms(io)));
            }
        }
        try process_group.wait_for_output(
            io,
            active[0..active_count],
            poll_fds,
            wait_ms,
        );
        try live_view.refresh(context.view, now_ms(io));
    }
}

//
// Reaps every child of smk's that has exited and starts settling the job it was the main process
// of. A child that is no job's is a process a job left behind that smk adopted as subreaper, and
// reaping it is all it needs.
//
fn reap_exited_jobs(
    context: *const LoopContext,
    scheduler: *lane_scheduler.Scheduler,
    records: []JobRecord,
) !void {
    if (windows_process.is_windows) {
        return reap_exited_jobs_windows(context, scheduler, records);
    }
    while (try process_group.reap_any_child()) |reaped| {
        for (scheduler.jobs, records, 0..) |job, *record, job_index| {
            if (is_main_process(job.state, record, reaped.pid)) {
                const start = lane_scheduler.mark_settling(scheduler, @intCast(job_index));
                begin_settling(context, record, reaped.exit_status, start);
                break;
            }
        }
    }
}

//
// Starts settling every job whose main process has exited, on Windows, where smk asks each job's
// process whether it has ended.
//
fn reap_exited_jobs_windows(
    context: *const LoopContext,
    scheduler: *lane_scheduler.Scheduler,
    records: []JobRecord,
) !void {
    for (scheduler.jobs, records, 0..) |job, *record, job_index| {
        if (job.state != .running and job.state != .stopping) {
            continue;
        }
        assert(record.is_started);
        const exit_status = try process_group.exit_status_if_ended(&record.process) orelse {
            continue;
        };
        const start = lane_scheduler.mark_settling(scheduler, @intCast(job_index));
        begin_settling(context, record, exit_status, start);
    }
}

//
// Records how a job's main process ended and starts settling the job.
//
fn begin_settling(
    context: *const LoopContext,
    record: *JobRecord,
    exit_status: lane_scheduler.ExitStatus,
    start: lane_scheduler.SettleStart,
) void {
    //
    // A job whose leftovers are not checked never has its group looked at again.
    //
    record.is_group_ended = record.is_leftover_allowed;
    record.settling = test_grace_period.begin(
        exit_status,
        start,
        !record.is_leftover_allowed,
        record.process.read_count,
        now_ms(context.io),
    );
}

//
// Reports whether `pid` is the main process of a job in `state` whose main process has not been
// reaped yet.
//
fn is_main_process(
    state: lane_scheduler.JobState,
    record: *const JobRecord,
    pid: std.posix.pid_t,
) bool {
    if (state != .running and state != .stopping) {
        return false;
    }
    assert(record.is_started);
    return record.process.pid == pid;
}

//
// Moves every settling job on a step: looks for the processes it left, kills them when their time
// is up, checks whether its output has all been copied, and finishes it once it has.
//
fn advance_settling_jobs(
    context: *const LoopContext,
    scheduler: *lane_scheduler.Scheduler,
    records: []JobRecord,
) !void {
    const io = context.io;
    for (scheduler.jobs, records, 0..) |job, *record, job_index| {
        if (job.state != .settling) {
            continue;
        }
        const settling = &record.settling;
        const is_check_due = now_ms(io) >= record.next_leftover_check_ms;
        if ((settling.stage == .grace or settling.stage == .confirming) and is_check_due) {
            record.next_leftover_check_ms = now_ms(io) + leftover_check_ms;
            var is_alive = false;
            if (try has_unknown_child(context, scheduler, records)) {
                is_alive = try is_leftover_alive(context, record);
            } else {
                record.is_group_ended = true;
            }
            const action = test_grace_period.check_leftovers(
                settling,
                is_alive,
                record.process.read_count,
                now_ms(io),
            );
            if (action == .kill) {
                try kill_job_leftovers(context, record);
            }
        }
        if (settling.stage == .draining) {
            test_grace_period.check_output(
                settling,
                record.process.read_count,
                record.process.is_output_ended,
                now_ms(io),
            );
        }
        if (settling.stage == .done) {
            try finish_job(context, scheduler, record, @intCast(job_index));
        }
    }
}

//
// Returns how long the loop may wait for output at `now_ms` while a job is in `state`, its output
// having ended at `output_ended_ms`: briefly for a while after its output ended and before its
// main process is reaped, as it is about to be, otherwise the usual pass.
//
pub fn wait_ms_for(state: lane_scheduler.JobState, output_ended_ms: ?i64, now_ms_value: i64) i32 {
    var wait_ms: i32 = poll_interval_ms;
    const is_main_running = state == .running or state == .stopping;
    if (output_ended_ms) |ended_ms| {
        if (is_main_running and now_ms_value - ended_ms < reap_poll_window_ms) {
            wait_ms = reap_poll_interval_ms;
        }
    }
    return wait_ms;
}

//
// Reports whether a job in `state` holds a lane and has a process smk watches.
//
fn is_active(state: lane_scheduler.JobState) bool {
    return lane_scheduler.holds_lane(state);
}

//
// Kills every job still running, and what it left running, after an error stopped the loop. A
// failure to kill one job's processes does not stop smk trying the others, and the error that
// stopped the loop, not this one, is what smk reports.
//
fn stop_every_job(
    context: *const LoopContext,
    scheduler: *const lane_scheduler.Scheduler,
    records: []JobRecord,
) void {
    for (scheduler.jobs, records) |job, *record| {
        if (is_active(job.state) and record.is_started) {
            kill_job_leftovers(context, record) catch {};
            process_group.close_process(context.io, &record.process);
        }
    }
}

//
// Starts one job: marks it started so it has a lane, makes its directory and environment, and
// starts its process. A process that cannot start fails the job; any other failure stops smk.
//
fn start_job(
    context: *const LoopContext,
    scheduler: *lane_scheduler.Scheduler,
    plan: LaunchPlan,
    record: *JobRecord,
    job_index: u32,
) !void {
    assert(!record.is_started);
    lane_scheduler.mark_started(scheduler, job_index, now_ms(context.io));
    const job = &scheduler.jobs[job_index];
    try live_view.start_job(context.view, job.lane, job.label, now_ms(context.io));

    const start_options = try prepare_launch(context, plan, job.lane, record);
    record.process = process_group.start_process(
        context.io,
        context.arena,
        &start_options,
    ) catch |err| {
        record.start_error = err;
        lane_scheduler.record_start_failure(scheduler, job_index);
        try live_view.finish_job(context.view, job, now_ms(context.io));
        return;
    };
    record.process.echo = live_view.lane_writer(context.view, job.lane);
    record.is_started = true;
}

//
// Makes what a job needs before its process starts, recording its directory and log in `record`,
// and returns how to start it.
//
fn prepare_launch(
    context: *const LoopContext,
    plan: LaunchPlan,
    lane: u32,
    record: *JobRecord,
) !process_group.StartOptions {
    assert(lane >= 1);
    const arena = context.arena;
    const environment = try arena.create(Environ.Map);
    switch (plan) {
        .script => |script| {
            environment.* = try test_environment.build_script_environment(
                arena,
                context.base_environment,
                context.config,
                context.suite_variables,
            );
            record.directory = context.test_runner_directory.root;
            record.working_dir = context.suite_variables.suite_dir;
            record.log_path = script.log_path;
            record.process_tag = try std.fmt.allocPrint(arena, "SMK_RUN_DIR={s}", .{
                context.suite_variables.run_dir,
            });
            record.is_leftover_allowed = true;
            return .{
                .script_path = script.script_path,
                .working_dir = context.suite_variables.suite_dir,
                .environment = environment,
                .log_path = script.log_path,
                .run_job = context.run_job,
            };
        },
        .test_copy => |test_copy| {
            const directory_name = try test_runner_directory.test_directory_name(
                arena,
                test_copy.test_name,
                test_copy.copy,
                context.repeat,
            );
            const test_dir = try test_runner_directory.create_test_directory(
                context.io,
                arena,
                context.test_runner_directory,
                directory_name,
            );
            const source_dir = try std.fs.path.join(arena, &.{
                context.suite_variables.suite_dir,
                test_copy.test_name,
            });
            const test_variables: test_environment.TestVariables = .{
                .test_name = test_copy.test_name,
                .test_dir = test_dir,
                .test_source_dir = source_dir,
                .lane = lane,
                .copy = test_copy.copy,
            };
            environment.* = try test_environment.build_test_environment(
                arena,
                context.base_environment,
                context.config,
                context.suite_variables,
                &test_variables,
            );
            record.directory = test_dir;
            record.working_dir = test_dir;
            record.log_path = try std.fs.path.join(arena, &.{ test_dir, "output.log" });
            record.process_tag = try std.fmt.allocPrint(arena, "SMK_TEST_DIR={s}", .{test_dir});
            return .{
                .script_path = try std.fs.path.join(arena, &.{ source_dir, "test.sh" }),
                .working_dir = test_dir,
                .environment = environment,
                .log_path = record.log_path,
                .run_job = context.run_job,
            };
        },
    }
}

//
// Finishes a job that has settled: notes in its log what it left running and any output smk did
// not copy, records its outcome and prints its result line.
//
fn finish_job(
    context: *const LoopContext,
    scheduler: *lane_scheduler.Scheduler,
    record: *JobRecord,
    job_index: u32,
) !void {
    const io = context.io;
    const settling = &record.settling;
    assert(settling.stage == .done);
    //
    // A stopped job is not failed for its leftovers, but one smk could not kill is still noted.
    //
    if (settling.has_leftover or settling.is_unkillable) {
        try write_note(io, record, report.leftover_note(settling.is_unkillable));
    }
    if (settling.is_output_cut_short) {
        try write_note(io, record, output_cut_short_note);
    }
    process_group.close_process(io, &record.process);

    const has_leftover = settling.has_leftover;
    const exit_status = settling.exit_status;
    lane_scheduler.record_exit(scheduler, job_index, exit_status, has_leftover, now_ms(io));
    try live_view.finish_job(context.view, &scheduler.jobs[job_index], now_ms(io));
}

//
// Appends `note` to the job's log and shows it with the job's output.
//
fn write_note(io: Io, record: *JobRecord, note: []const u8) !void {
    try record.process.log_file.writeStreamingAll(io, note);
    if (record.process.echo) |writer| {
        try writer.writeAll(note);
    }
}

//
// Reports whether smk has a child other than the main process of a job still running, or cannot
// find out.
//
// On Linux smk is a subreaper, so a process a job left running whose parent has exited becomes
// smk's child. When smk's only children are running jobs' main processes, a job whose main
// process smk has reaped left no process alive, and the look through every process can be left
// out; that look is most of the time smk spends on a quick test.
//
fn has_unknown_child(
    context: *const LoopContext,
    scheduler: *const lane_scheduler.Scheduler,
    records: []const JobRecord,
) !bool {
    var children: std.ArrayList(std.posix.pid_t) = .empty;
    defer children.deinit(context.gpa);
    if (!try process_scan.list_own_children(context.io, context.gpa, "/proc", &children)) {
        return true;
    }
    for (children.items) |child| {
        if (!is_running_main_process(scheduler, records, child)) {
            return true;
        }
    }
    return false;
}

//
// Reports whether `pid` is the main process of a job in `scheduler` that has not been reaped.
//
fn is_running_main_process(
    scheduler: *const lane_scheduler.Scheduler,
    records: []const JobRecord,
    pid: std.posix.pid_t,
) bool {
    for (scheduler.jobs, records) |job, *record| {
        if (is_main_process(job.state, record, pid)) {
            return true;
        }
    }
    return false;
}

//
// Reports whether a process the job started is still alive, in its process group or out of it.
//
fn is_leftover_alive(context: *const LoopContext, record: *JobRecord) !bool {
    //
    // On Windows no process can leave the job's job object, so it alone says.
    //
    if (windows_process.is_windows) {
        return try windows_process.active_process_count(record.process.job) > 0;
    }
    if (!record.is_group_ended) {
        const is_group_alive = try process_scan.is_any_matching(context.io, context.gpa, .{
            .group = record.process.pid,
        });
        if (is_group_alive) {
            return true;
        }
        record.is_group_ended = true;
    }
    return process_scan.is_any_matching(context.io, context.gpa, .{
        .tag = record.process_tag,
    });
}

//
// Kills every process the job started that is still running, in its process group or out of it.
//
fn kill_job_leftovers(context: *const LoopContext, record: *const JobRecord) !void {
    if (windows_process.is_windows) {
        _ = try windows_process.terminate_job(record.process.job);
        return;
    }
    if (!record.is_group_ended) {
        _ = try process_group.kill_leftovers(record.process.pid);
    }
    _ = try process_scan.kill_matching_processes(context.io, context.gpa, .{
        .tag = record.process_tag,
    });
}

//
// Returns the time in milliseconds on a clock that only moves forward, for deadlines.
//
fn now_ms(io: Io) i64 {
    return Io.Timestamp.now(io, .awake).toMilliseconds();
}

//
// Describes why a job's process could not start, for its entry in the failure report.
//
pub fn start_failure_text(arena: Allocator, err: anyerror) Allocator.Error![]const u8 {
    if (err == process_group.StartError.BashNotFound) {
        return "smk found no bash in the PATH this job runs with, so it could not start it.\n";
    }
    return std.fmt.allocPrint(arena, "smk could not start bash for this job: {s}.\n", .{
        @errorName(err),
    });
}

test {
    _ = @import("lane-runner.test.zig");
}
