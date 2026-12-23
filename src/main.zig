//
// The entry point of smk. It carries out one smk command line: reads the options, finds the suite
// and its tests, then lists them or runs setup.sh, the tests and teardown.sh, prints the report and
// returns the exit code.
//

const std = @import("std");
const build_options = @import("build_options");
const options_module = @import("config/options.zig");
const suite_location = @import("config/suite-location.zig");
const suite_config = @import("config/suite-config.zig");
const test_discovery = @import("config/test-discovery.zig");
const test_config = @import("config/test-config.zig");
const selection = @import("config/selection.zig");
const run_settings = @import("config/run-settings.zig");
const test_runner_directory = @import("run/test-runner-directory.zig");
const test_environment = @import("run/test-environment.zig");
const lane_scheduler = @import("run/lane-scheduler.zig");
const lane_runner = @import("run/lane-runner.zig");
const report = @import("output/report.zig");
const interrupt = @import("run/interrupt.zig");
const guarded_output = @import("output/guarded-output.zig");
const process_scan = @import("processes/process-scan.zig");
const test_grace_period = @import("run/test-grace-period.zig");
const supervisor = @import("run/supervisor.zig");
const process_group = @import("processes/process-group.zig");
const windows_process = @import("processes/windows-process.zig");
const live_view = @import("output/live-view.zig");
const failure_report = @import("output/failure-report.zig");

const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Io = std.Io;
const Environ = std.process.Environ;

//
// The exit code for a run where every job passed, and for `list`, `--list`, `--help` and
// `--version`.
//
const exit_passed: u8 = 0;

//
// The exit code for a run where a job did not pass, and for an error that stopped smk.
//
const exit_failed: u8 = 1;

//
// The exit code for a mistake on the command line, in smoke.toml or in the suite, found before any
// job started.
//
const exit_usage: u8 = 2;

//
// The exit code for a run stopped by SIGINT or SIGTERM: 128 plus SIGINT's number, as shells use.
//
const exit_interrupted: u8 = 130;

//
// What `smk --help` prints.
//
const usage_text =
    \\Usage: smk [options] [selection...]
    \\       smk [options] list [selection...]
    \\
    \\Runs a project's smoke tests: every directory in the suite that holds a test.sh.
    \\smk list prints the selected tests, each with the description from its test.toml.
    \\
    \\A selection is a comma-separated list of test names, globs such as 'create-*' or
    \\numbers, where 3 selects the test whose name starts with 3-. No selection runs every test.
    \\
    \\Options:
    \\  --lanes N          Run up to N tests at once (SMK_LANES, smoke.toml, default 5).
    \\  --output MODE      How to show running tests' output: lanes shows the last lines of
    \\                     each, full shows every line with its lane (smoke.toml, default
    \\                     lanes, or full with --lanes 1).
    \\  --lines N          How many lines of each test the lanes view shows (smoke.toml,
    \\                     default 5).
    \\  --suite DIR        Use the suite in DIR instead of the nearest smoke-tests/.
    \\  --list             Print the selected tests and run none.
    \\  --repeat N         Start N copies of each selected test at once, to find collisions.
    \\  --fail-fast        After the first failure start no more tests and stop the rest.
    \\  --keep             Keep the directories of tests that passed.
    \\  --timeout SECONDS  Give every test this timeout (SMK_TIMEOUT_SECONDS).
    \\  --version          Print the version.
    \\  -h, --help         Print this text.
    \\
    \\Exit codes: 0 every test passed, 1 a test did not pass, 2 a usage or suite error,
    \\130 interrupted.
    \\
    \\https://github.com/ashleydavis/smoker
    \\
;

//
// Runs the command line smk was started with and returns the exit code.
//
// Every error that stops smk arrives here and is printed with the step smk was on, so a failure
// to read a file or start a process names what smk was doing when it happened.
//
pub fn main(init: std.process.Init) u8 {
    var step: []const u8 = "reading the command line";
    //
    // Streaming writers write at the file's own offset, so smk's output follows what a script
    // wrote to the same file before it, rather than overwriting it from the start.
    //
    var out_writer = Io.File.stdout().writerStreaming(init.io, &.{});
    var err_writer = Io.File.stderr().writerStreaming(init.io, &.{});
    const streams: Streams = .{
        .out = &out_writer.interface,
        .out_file_writer = &out_writer,
        .err = &err_writer.interface,
    };
    return run_steps(init, &streams, &step) catch |err| {
        std.debug.print("smk stopped: {s} while {s}.\n", .{ @errorName(err), step });
        return exit_failed;
    };
}

//
// Where smk writes: `out` for results and listings, `err` for problems.
//
const Streams = struct {
    //
    // Standard output.
    //
    out: *Io.Writer,
    //
    // Standard output as a file writer, which run_suite guards while tests run.
    //
    out_file_writer: *Io.File.Writer,
    //
    // Standard error.
    //
    err: *Io.Writer,
};

//
// Reads the command line, the suite and its settings, then lists or runs the selected tests.
// Updates `step` before each step, for main's error message.
//
fn run_steps(init: std.process.Init, streams: *const Streams, step: *[]const u8) !u8 {
    const io = init.io;
    const arena = init.arena.allocator();
    const argv = try init.minimal.args.toSlice(arena);
    assert(argv.len >= 1);

    const parsed = try options_module.parse_options(arena, argv[1..]);
    const options = switch (parsed) {
        .options => |valid_options| valid_options,
        .usage_error => |message| {
            try streams.err.print("smk: {s}\nRun smk --help for the options.\n", .{message});
            return exit_usage;
        },
    };
    if (options.is_help) {
        try streams.out.writeAll(usage_text);
        return exit_passed;
    }
    if (options.is_version) {
        try streams.out.print("smk {s}\n", .{build_options.version});
        return exit_passed;
    }

    step.* = "finding the suite";
    const working_path = try std.process.currentPathAlloc(io, arena);
    const location = try suite_location.locate_suite(io, arena, working_path, options.suite_path);
    const suite_dir = switch (location) {
        .path => |path| path,
        .problem => |message| return report_problem(streams, message),
    };

    step.* = "reading smoke.toml";
    const config_path = try std.fs.path.join(arena, &.{
        suite_dir,
        suite_location.config_file_name,
    });
    const source = try Io.Dir.cwd().readFileAllocOptions(
        io,
        config_path,
        arena,
        .unlimited,
        .of(u8),
        0,
    );
    const config = switch (try suite_config.parse_suite_config(arena, source)) {
        .config => |valid_config| valid_config,
        .problem => |message| return report_problem(streams, message),
    };

    step.* = "finding the tests";
    const test_names = switch (try test_discovery.discover_tests(io, arena, suite_dir)) {
        .names => |names| names,
        .problem => |message| return report_problem(streams, message),
    };
    if (test_names.len == 0) {
        return report_problem(streams, try std.fmt.allocPrint(
            arena,
            "The suite {s} has no tests. A test is a directory in it that holds a test.sh.",
            .{suite_dir},
        ));
    }
    if (suite_config.find_unknown_timeout_name(&config, test_names)) |unknown_name| {
        return report_problem(streams, try std.fmt.allocPrint(
            arena,
            "smoke.toml sets a timeout for the test {s}, which the suite does not have.",
            .{unknown_name},
        ));
    }
    const selected = try selection.select_tests(arena, test_names, options.patterns);
    const selected_names = switch (selected) {
        .names => |names| names,
        .unmatched_pattern => |pattern| return report_problem(streams, try std.fmt.allocPrint(
            arena,
            "No test matches \"{s}\". Run smk --list to see the suite's tests.",
            .{pattern},
        )),
    };
    const settings = switch (try run_settings.resolve_run_settings(
        arena,
        &options,
        init.environ_map,
        &config,
    )) {
        .settings => |valid_settings| valid_settings,
        .problem => |message| return report_problem(streams, message),
    };

    if (options.is_list) {
        for (selected_names) |name| {
            try streams.out.print("{s}\n", .{name});
        }
        return exit_passed;
    }
    if (options.is_list_command) {
        step.* = "reading the tests' test.toml files";
        const test_configs = switch (try test_config.read_test_configs(
            io,
            arena,
            suite_dir,
            selected_names,
        )) {
            .configs => |configs| configs,
            .problem => |message| return report_problem(streams, message),
        };
        step.* = "checking whether the output is a terminal";
        const list_style: report.Style = .{
            .is_color = report.is_color_wanted(
                try is_escape_terminal(io),
                init.environ_map.get("NO_COLOR"),
            ),
        };
        for (selected_names, test_configs, 0..) |name, test_metadata, index| {
            try report.write_list_entry(
                streams.out,
                name,
                test_metadata.description,
                index == 0,
                list_style,
            );
        }
        return exit_passed;
    }

    const plan: RunPlan = .{
        .suite_dir = suite_dir,
        .config = &config,
        .settings = &settings,
        .options = &options,
        .test_names = selected_names,
    };
    return run_suite(init, streams, step, &plan);
}

//
// Prints a problem found before any job started and returns the usage exit code.
//
fn report_problem(streams: *const Streams, message: []const u8) !u8 {
    try streams.err.print("smk: {s}\n", .{message});
    return exit_usage;
}

//
// Everything decided before a run starts.
//
const RunPlan = struct {
    //
    // The suite directory, absolute.
    //
    suite_dir: []const u8,
    //
    // The suite's settings.
    //
    config: *const suite_config.SuiteConfig,
    //
    // The lane count and timeout override.
    //
    settings: *const run_settings.RunSettings,
    //
    // The command line.
    //
    options: *const options_module.Options,
    //
    // The tests to run, in order.
    //
    test_names: []const []const u8,
};

//
// One phase of a run and what the loop recorded about its jobs.
//
const Phase = struct {
    //
    // The phase's jobs and decisions.
    //
    scheduler: lane_scheduler.Scheduler,
    //
    // How to start each job.
    //
    plans: []lane_runner.LaunchPlan,
    //
    // What the loop recorded about each job.
    //
    records: []lane_runner.JobRecord,
};

//
// Makes the test runner directory, runs setup.sh, the tests and teardown.sh, prints the report,
// cleans up and returns the exit code.
//
fn run_suite(
    init: std.process.Init,
    streams: *const Streams,
    step: *[]const u8,
    plan: *const RunPlan,
) !u8 {
    const io = init.io;
    const arena = init.arena.allocator();
    step.* = "starting the run's process";
    if (try supervisor.start_run_process()) |run_exit_code| {
        return run_exit_code;
    }
    interrupt.install_interrupt_handlers();
    supervisor.unblock_stop_signals();
    step.* = "making smk the parent of processes the tests leave behind";
    try process_scan.become_subreaper();
    step.* = "making the job object the run's processes belong to";
    const run_job = try windows_process.create_run_job();
    var guarded_out = guarded_output.GuardedOutput.init(streams.out_file_writer);
    const out = &guarded_out.interface;

    step.* = "looking for the directory for temporary files in TMPDIR, TEMP and TMP";
    const working_path = try std.process.currentPathAlloc(io, arena);
    const temp_root = try test_runner_directory.temp_root(arena, init.environ_map, working_path);
    step.* = "making the test runner directory";
    var run_id_buffer: [test_runner_directory.run_id_length]u8 = undefined;
    const directories = try test_runner_directory.create_unique_test_runner_directory(
        io,
        arena,
        temp_root,
        &run_id_buffer,
    );
    const run_id: []const u8 = &run_id_buffer;
    const suite_variables: test_environment.SuiteVariables = .{
        .suite_dir = plan.suite_dir,
        .run_dir = directories.setup_dir,
        .run_id = run_id,
    };
    const lanes = plan.settings.lanes;
    step.* = "raising the limit on open files";
    try process_group.raise_open_file_limit(lanes);
    step.* = "checking whether the output is a terminal";
    const is_terminal = try is_escape_terminal(io);
    const style: report.Style = .{
        .is_color = report.is_color_wanted(is_terminal, init.environ_map.get("NO_COLOR")),
    };
    const view = try live_view.init(arena, init.gpa, out, .{
        .mode = plan.settings.output_mode,
        .lines = plan.settings.output_lines,
        .is_terminal = is_terminal,
        .style = style,
    }, lanes);
    defer live_view.deinit(view);
    var context: lane_runner.LoopContext = .{
        .io = io,
        .arena = arena,
        .gpa = init.gpa,
        .view = view,
        .is_interruptible = true,
        .base_environment = init.environ_map,
        .config = plan.config,
        .suite_variables = &suite_variables,
        .test_runner_directory = &directories,
        .repeat = plan.options.repeat,
        .run_job = run_job,
    };
    const job_count = plan.test_names.len * plan.options.repeat;
    try out.print("smk: {d} tests in {d} lanes. Files in {s}\n", .{
        job_count,
        lanes,
        directories.root,
    });

    //
    // An error that stops a phase still lets teardown.sh run, so the run cleans up what setup.sh
    // and the tests made before smk stops with the error.
    //
    var phase_failure: ?PhaseFailure = null;
    step.* = "running setup.sh";
    var setup = try make_script_phase(io, arena, plan, &directories, "setup");
    if (setup) |*setup_phase| {
        const setup_plans = setup_phase.plans;
        const setup_records = setup_phase.records;
        const setup_scheduler = &setup_phase.scheduler;
        lane_runner.run_scripts(&context, setup_scheduler, setup_plans, setup_records) catch |err| {
            record_failure(&phase_failure, err, step.*);
        };
    }

    step.* = "running the tests";
    var tests = try make_test_phase(arena, plan);
    if (phase_failure == null) {
        const setup_stop = phase_stop_reason(setup);
        if (setup_stop == .none) {
            lane_runner.run_scripts(
                &context,
                &tests.scheduler,
                tests.plans,
                tests.records,
            ) catch |err| {
                record_failure(&phase_failure, err, step.*);
            };
        } else {
            lane_scheduler.cancel_scheduler(&tests.scheduler, setup_stop);
            lane_scheduler.close_scheduler(&tests.scheduler);
        }
    }

    step.* = "running teardown.sh";
    context.is_interruptible = false;
    var teardown: ?Phase = null;
    run_teardown(&context, plan, &directories, &teardown) catch |err| {
        record_failure(&phase_failure, err, step.*);
    };

    //
    // The sweep runs whatever happened before it, so nothing the run started outlives smk.
    //
    step.* = "looking for processes the run left running";
    const sweep: RunSweep = .{
        .io = io,
        .gpa = init.gpa,
        .arena = arena,
        .directories = &directories,
        .run_job = run_job,
    };
    const leftovers = kill_run_leftovers(&sweep) catch |err| {
        return first_failure(&phase_failure, err, step);
    };
    if (phase_failure) |failure| {
        return first_failure(&phase_failure, failure.err, step);
    }
    const is_run_leftover = leftovers.is_any_found;
    if (is_run_leftover) {
        try out.writeAll(report.run_leftover_note(leftovers.is_any_left));
    }

    step.* = "writing the report";
    const phases = [_]?*const Phase{ optional_phase(&setup), &tests, optional_phase(&teardown) };
    var phase_results: [phases.len]report.PhaseResults = undefined;
    var phase_count: usize = 0;
    for (phases) |maybe_phase| {
        if (maybe_phase) |phase| {
            try write_failure_details(io, arena, init.gpa, out, phase, style);
            phase_results[phase_count] = try results_of(arena, phase);
            phase_count += 1;
        }
    }
    try report.write_result_lists(out, phase_results[0..phase_count], style);
    const counts = lane_scheduler.count_outcomes(&tests.scheduler);
    try report.write_summary(out, &counts, style);
    try report.write_rerun_command(out, tests.scheduler.jobs, plan.options.suite_path);

    step.* = "deleting the test runner directory";
    var is_every_job_passed = !is_run_leftover;
    for (phases) |maybe_phase| {
        if (maybe_phase) |phase| {
            if (!lane_scheduler.is_all_passed(&phase.scheduler)) {
                is_every_job_passed = false;
            }
        }
    }
    if (plan.options.is_keep) {
        try out.print("The run's files are in {s}\n", .{directories.root});
    } else {
        if (is_every_job_passed) {
            const delete_error = test_runner_directory.delete_directory(io, directories.root);
            try report.write_delete_failure(out, directories.root, delete_error);
        } else {
            try delete_passed_test_directories(io, out, &tests);
            try out.print("The failed tests' files are in {s}\n", .{directories.root});
        }
    }

    if (guarded_out.stopping_error()) |lost_error| {
        try streams.err.print(
            "smk: could not write to standard output ({s}), so it stopped the tests and ran " ++
                "teardown.sh.\n",
            .{@errorName(lost_error)},
        );
        return exit_failed;
    }
    if (interrupt.is_interrupt_requested()) {
        return exit_interrupted;
    }
    if (is_every_job_passed) {
        return exit_passed;
    }
    return exit_failed;
}

//
// An error that stopped a phase, kept until teardown.sh has run.
//
const PhaseFailure = struct {
    //
    // The error.
    //
    err: anyerror,
    //
    // What smk was doing, for the message.
    //
    step: []const u8,
};

//
// Records `err`, which stopped smk at `step`, unless an earlier error is already recorded: the
// first error is the one smk reports.
//
fn record_failure(failure: *?PhaseFailure, err: anyerror, step: []const u8) void {
    if (failure.* == null) {
        failure.* = .{
            .err = err,
            .step = step,
        };
    }
}

//
// Records `err` as record_failure does, then returns the first error recorded and sets `step` to
// what smk was doing when it happened, for main's message.
//
fn first_failure(failure: *?PhaseFailure, err: anyerror, step: *[]const u8) anyerror {
    record_failure(failure, err, step.*);
    const first = failure.*.?;
    step.* = first.step;
    return first.err;
}

//
// Makes the teardown phase, if the suite has a teardown.sh, into `teardown` and runs it.
//
fn run_teardown(
    context: *const lane_runner.LoopContext,
    plan: *const RunPlan,
    directories: *const test_runner_directory.TestRunnerDirectory,
    teardown: *?Phase,
) !void {
    teardown.* = try make_script_phase(context.io, context.arena, plan, directories, "teardown");
    if (teardown.*) |*teardown_phase| {
        try lane_runner.run_scripts(
            context,
            &teardown_phase.scheduler,
            teardown_phase.plans,
            teardown_phase.records,
        );
    }
}

//
// What the sweep at the end of a run needs.
//
const RunSweep = struct {
    //
    // The I/O implementation.
    //
    io: Io,
    //
    // For the process scans, which free their memory as they end.
    //
    gpa: Allocator,
    //
    // For the run's tag.
    //
    arena: Allocator,
    //
    // The run's directories.
    //
    directories: *const test_runner_directory.TestRunnerDirectory,
    //
    // The run's job object, on Windows.
    //
    run_job: windows_process.RunJob,
};

//
// Kills what the run left running once every phase has ended: processes with the run's
// SMK_RUN_DIR in their environment, such as a service setup.sh started and teardown.sh did not
// stop, and on Linux any process left with the run's process as its parent. They first get the
// grace period a test's leftovers get, so a service teardown.sh stopped has time to finish
// exiting. Reports whether there were any and whether any survived.
//
fn kill_run_leftovers(sweep: *const RunSweep) !process_scan.KillResult {
    if (windows_process.is_windows) {
        return kill_run_leftovers_windows(sweep);
    }
    const run_tag = try std.fmt.allocPrint(sweep.arena, "SMK_RUN_DIR={s}", .{
        sweep.directories.setup_dir,
    });
    const tag_query: process_scan.Query = .{
        .tag = run_tag,
    };
    const children_query: process_scan.Query = .{
        .children_of = std.c.getpid(),
    };
    const deadline_ms = sweep_now_ms(sweep.io) + test_grace_period.leftover_grace_ms;
    while (sweep_now_ms(sweep.io) < deadline_ms) {
        const is_tagged_alive = try process_scan.is_any_matching(sweep.io, sweep.gpa, tag_query);
        const is_child_alive = try process_scan.is_any_matching(
            sweep.io,
            sweep.gpa,
            children_query,
        );
        if (!is_tagged_alive and !is_child_alive) {
            break;
        }
        try sweep.io.sleep(.fromMilliseconds(sweep_check_ms), .awake);
    }
    const tagged = try process_scan.kill_matching_processes(sweep.io, sweep.gpa, tag_query);
    const children = try process_scan.kill_matching_processes(sweep.io, sweep.gpa, children_query);
    return .{
        .is_any_found = tagged.is_any_found or children.is_any_found,
        .is_any_left = tagged.is_any_left or children.is_any_left,
    };
}

//
// Kills what the run left running, as kill_run_leftovers does, on Windows: every process still in
// the run's job object, after the same grace period. Each test's leftovers were killed as it
// finished, so what is left came from setup.sh or teardown.sh.
//
fn kill_run_leftovers_windows(sweep: *const RunSweep) !process_scan.KillResult {
    const deadline_ms = sweep_now_ms(sweep.io) + test_grace_period.leftover_grace_ms;
    while (sweep_now_ms(sweep.io) < deadline_ms) {
        if (try windows_process.active_process_count(sweep.run_job) == 0) {
            break;
        }
        try sweep.io.sleep(.fromMilliseconds(sweep_check_ms), .awake);
    }
    const is_any_found = try windows_process.terminate_job(sweep.run_job);
    try sweep.io.sleep(.fromMilliseconds(sweep_check_ms), .awake);
    return .{
        .is_any_found = is_any_found,
        .is_any_left = try windows_process.active_process_count(sweep.run_job) > 0,
    };
}

//
// Reports whether smk's output is a terminal that acts on the escape codes the live view writes.
// A Windows console does only once smk asks it to.
//
fn is_escape_terminal(io: Io) !bool {
    if (!try Io.File.stdout().isTty(io)) {
        return false;
    }
    if (windows_process.is_windows) {
        return windows_process.enable_escape_codes();
    }
    return true;
}

//
// How often, in milliseconds, the sweep looks again while the run's leftovers have time to end.
//
const sweep_check_ms = 20;

//
// Returns the time in milliseconds on a clock that only moves forward, for the sweep's deadline.
//
fn sweep_now_ms(io: Io) i64 {
    return Io.Timestamp.now(io, .awake).toMilliseconds();
}

//
// Returns a pointer to a phase that may be missing, for the list of phases the report walks.
//
fn optional_phase(phase: *const ?Phase) ?*const Phase {
    if (phase.*) |*present| {
        return present;
    }
    return null;
}

//
// Returns why a missing or finished setup phase stops the tests: an interrupt, a failure or none.
//
fn phase_stop_reason(phase: ?Phase) lane_scheduler.StopReason {
    const setup_phase = phase orelse return .none;
    if (setup_phase.scheduler.stop_reason == .interrupt) {
        return .interrupt;
    }
    if (!lane_scheduler.is_all_passed(&setup_phase.scheduler)) {
        return .failure;
    }
    return .none;
}

//
// Builds the phase for `<name>.sh` in the suite, or returns null when the suite has no such
// script.
//
fn make_script_phase(
    io: Io,
    arena: Allocator,
    plan: *const RunPlan,
    directories: *const test_runner_directory.TestRunnerDirectory,
    name: []const u8,
) !?Phase {
    const script_name = try std.fmt.allocPrint(arena, "{s}.sh", .{name});
    const script_path = try std.fs.path.join(arena, &.{ plan.suite_dir, script_name });
    if (!try suite_location.is_file_present(io, script_path)) {
        return null;
    }
    const log_name = try std.fmt.allocPrint(arena, "{s}.log", .{name});
    const jobs = try arena.alloc(lane_scheduler.Job, 1);
    jobs[0] = .{
        .label = name,
        .test_name = "",
        .timeout_ms = @as(i64, plan.config.setup_timeout_seconds) * std.time.ms_per_s,
    };
    const plans = try arena.alloc(lane_runner.LaunchPlan, 1);
    plans[0] = .{
        .script = .{
            .script_path = script_path,
            .log_path = try std.fs.path.join(arena, &.{ directories.root, log_name }),
        },
    };
    const records = try arena.alloc(lane_runner.JobRecord, 1);
    records[0] = .{};
    return .{
        .scheduler = .{
            .jobs = jobs,
            .lanes = 1,
            .is_fail_fast = true,
        },
        .plans = plans,
        .records = records,
    };
}

//
// Builds the phase that runs every copy of every selected test, copies of one test side by side
// so they start together.
//
fn make_test_phase(arena: Allocator, plan: *const RunPlan) !Phase {
    const repeat = plan.options.repeat;
    const job_count = plan.test_names.len * repeat;
    const jobs = try arena.alloc(lane_scheduler.Job, job_count);
    const plans = try arena.alloc(lane_runner.LaunchPlan, job_count);
    const records = try arena.alloc(lane_runner.JobRecord, job_count);

    var job_index: usize = 0;
    for (plan.test_names) |test_name| {
        const timeout_seconds = run_settings.timeout_seconds_for_test(
            plan.settings,
            plan.config,
            test_name,
        );
        var copy: u32 = 1;
        while (copy <= repeat) : (copy += 1) {
            var label = test_name;
            if (repeat > 1) {
                label = try std.fmt.allocPrint(arena, "{s}#{d}", .{ test_name, copy });
            }
            var lanes_needed: u32 = 1;
            if (copy == 1) {
                lanes_needed = repeat;
            }
            jobs[job_index] = .{
                .label = label,
                .test_name = test_name,
                .timeout_ms = @as(i64, timeout_seconds) * std.time.ms_per_s,
                .lanes_needed = lanes_needed,
            };
            plans[job_index] = .{
                .test_copy = .{
                    .test_name = test_name,
                    .copy = copy,
                },
            };
            records[job_index] = .{};
            job_index += 1;
        }
    }
    assert(job_index == job_count);
    return .{
        .scheduler = .{
            .jobs = jobs,
            .lanes = plan.settings.lanes,
            .is_fail_fast = plan.options.is_fail_fast,
        },
        .plans = plans,
        .records = records,
    };
}

//
// Prints the details of every job in `phase` that started and did not pass: its working
// directory, what its temporary directory holds and its logs, or why it could not start.
//
fn write_failure_details(
    io: Io,
    arena: Allocator,
    gpa: Allocator,
    out: *Io.Writer,
    phase: *const Phase,
    style: report.Style,
) !void {
    for (phase.scheduler.jobs, phase.records) |*job, record| {
        if (job.outcome == .passed or job.outcome == .not_run) {
            continue;
        }
        var start_failure: ?[]const u8 = null;
        if (record.start_error) |err| {
            start_failure = try lane_runner.start_failure_text(arena, err);
        }
        var test_dir: ?[]const u8 = null;
        if (job.test_name.len > 0) {
            test_dir = record.directory;
        }
        try failure_report.write_job_failure(io, arena, gpa, out, &.{
            .job = job,
            .working_dir = record.working_dir,
            .log_path = record.log_path,
            .test_dir = test_dir,
            .start_failure = start_failure,
            .style = style,
        });
    }
}

//
// Returns the jobs of `phase` with where each one's files are, for the result lists. Allocates
// from `arena`.
//
fn results_of(arena: Allocator, phase: *const Phase) !report.PhaseResults {
    const files = try arena.alloc(report.JobFiles, phase.records.len);
    for (files, phase.records) |*job_files, record| {
        job_files.* = .{ .working_dir = record.working_dir, .log_path = record.log_path };
    }
    return .{ .jobs = phase.scheduler.jobs, .files = files };
}

//
// Deletes the directory of every test copy that passed, so the test runner directory left for the
// person holds only what they need to look at.
//
fn delete_passed_test_directories(io: Io, out: *Io.Writer, tests: *const Phase) !void {
    for (tests.scheduler.jobs, tests.records) |job, record| {
        if (job.outcome == .passed) {
            const delete_error = test_runner_directory.delete_directory(io, record.directory);
            try report.write_delete_failure(out, record.directory, delete_error);
        }
    }
}

test {
    _ = @import("config/glob.zig");
    _ = @import("config/options.zig");
    _ = @import("config/run-settings.zig");
    _ = @import("config/selection.zig");
    _ = @import("config/suite-config.zig");
    _ = @import("config/suite-location.zig");
    _ = @import("config/test-config.zig");
    _ = @import("config/test-discovery.zig");
    _ = @import("config/toml-config.zig");
    _ = @import("output/failure-report.zig");
    _ = @import("output/guarded-output.zig");
    _ = @import("output/live-view.zig");
    _ = @import("output/report.zig");
    _ = @import("processes/process-group.zig");
    _ = @import("processes/process-scan.zig");
    _ = @import("processes/windows-process.zig");
    _ = @import("run/interrupt.zig");
    _ = @import("run/test-grace-period.zig");
    _ = @import("run/lane-scheduler.zig");
    _ = @import("run/test-runner-directory.zig");
    _ = @import("run/lane-runner.zig");
    _ = @import("run/supervisor.zig");
    _ = @import("run/test-environment.zig");
}
