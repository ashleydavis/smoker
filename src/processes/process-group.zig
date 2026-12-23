//
// Starts a job's script under bash in a process group of its own, copies its output into its log,
// reaps it and signals its group. A group per job is what lets smk stop everything a test started
// when it runs out of time, and find the processes it left running. On Windows, which has no
// process groups, windows-process.zig starts the job in a job object instead, and the lane runner
// asks that.
//

const std = @import("std");
const builtin = @import("builtin");
const lane_scheduler = @import("../run/lane-scheduler.zig");
const windows_process = @import("windows-process.zig");

const assert = std.debug.assert;
const posix = std.posix;
const Allocator = std.mem.Allocator;
const Io = std.Io;

//
// The most bytes copied from a job's output in one read.
//
const read_buffer_bytes = 16 * 1024;

//
// The most reads copied from one job's output in one pass of the lane runner: enough to keep up
// with a job that writes fast, few enough that one chatty job cannot hold up the others for long.
//
const reads_per_pass_max = 16;

//
// What start_process needs to start a job.
//
pub const StartOptions = struct {
    //
    // The script bash runs.
    //
    script_path: []const u8,
    //
    // The directory the script starts in.
    //
    working_dir: []const u8,
    //
    // The script's whole environment. Its PATH is where bash is looked up.
    //
    environment: *const std.process.Environ.Map,
    //
    // The file the script's output is copied into.
    //
    log_path: []const u8,
    //
    // The run's job object, which the job's own sits inside, on Windows.
    //
    run_job: windows_process.RunJob,
};

//
// A job's process while smk watches it.
//
pub const RunningProcess = struct {
    //
    // The process bash runs the script in. Its pid is also its process group's id. On Windows it is
    // the process's handle.
    //
    pid: posix.pid_t,
    //
    // The job object every process the job starts belongs to, on Windows. start_process sets it.
    //
    job: windows_process.JobHandle = undefined,
    //
    // The read end of the pipe the script's stdout and stderr both write to.
    //
    output: Io.File,
    //
    // The job's log, which receives everything read from `output`.
    //
    log_file: Io.File,
    //
    // Whether every process holding the pipe's write end has closed it.
    //
    is_output_ended: bool = false,
    //
    // How many reads have copied output, so the lane runner can tell when more has arrived.
    //
    read_count: u64 = 0,
    //
    // Where the output is shown besides the log, while smk shows it.
    //
    echo: ?*Io.Writer = null,
};

//
// The error start_process returns when no directory on the job's PATH holds bash.
//
pub const StartError = error{BashNotFound};

//
// The name bash's program has: bash.exe on Windows.
//
const bash_name = std.fmt.comptimePrint("bash{s}", .{builtin.os.tag.exeFileExt(builtin.cpu.arch)});

//
// Starts `bash <script_path>` in a new process group, with stdin from /dev/null and stdout and
// stderr going to one pipe smk reads. Allocates from `arena`.
//
pub fn start_process(io: Io, arena: Allocator, options: *const StartOptions) !RunningProcess {
    assert(std.fs.path.isAbsolute(options.script_path));
    assert(std.fs.path.isAbsolute(options.log_path));

    const log_file = try Io.Dir.cwd().createFile(io, options.log_path, .{});
    errdefer log_file.close(io);

    const bash_path = try find_executable(
        io,
        arena,
        options.environment,
        options.working_dir,
        bash_name,
    ) orelse {
        return StartError.BashNotFound;
    };
    if (windows_process.is_windows) {
        const started = try windows_process.start_job(arena, &.{
            .bash_path = bash_path,
            .script_path = options.script_path,
            .working_dir = options.working_dir,
            .environment = options.environment,
            .run_job = options.run_job,
        });
        return .{
            .pid = started.process,
            .job = started.job,
            .output = .{
                .handle = started.output,
                .flags = .{
                    .nonblocking = false,
                },
            },
            .log_file = log_file,
        };
    }

    //
    // Close-on-exec, so a job started later does not inherit this job's pipe and keep it open
    // after this job ends. The child gets the write end as its stdout and stderr, which clears the
    // flag on those two descriptors only.
    //
    const pipe_ends = try Io.Threaded.pipe2(.{
        .CLOEXEC = true,
    });
    const output: Io.File = .{
        .handle = pipe_ends[0],
        .flags = .{
            .nonblocking = false,
        },
    };
    errdefer output.close(io);
    const write_end: Io.File = .{
        .handle = pipe_ends[1],
        .flags = .{
            .nonblocking = false,
        },
    };
    defer write_end.close(io);

    const child = try std.process.spawn(io, .{
        .argv = &.{ bash_path, options.script_path },
        .cwd = .{
            .path = options.working_dir,
        },
        .environ_map = options.environment,
        .stdin = .ignore,
        .stdout = .{
            .file = write_end,
        },
        .stderr = .{
            .file = write_end,
        },
        .pgid = 0,
    });
    const pid = child.id.?;
    assert(pid > 0);
    return .{
        .pid = pid,
        .output = output,
        .log_file = log_file,
    };
}

//
// Returns the path of the first executable file called `name` in a directory of the PATH in
// `environment`, or null when there is none. As in a shell, a relative directory is taken from
// the job's `working_dir`, an empty one is `working_dir` itself, and an entry that cannot be
// looked in, a file smk may not run and a directory called `name` are passed over.
//
// smk looks bash up in the job's own PATH, rather than its own, so smoke.toml's `env` decides
// which bash a suite runs under.
//
pub fn find_executable(
    io: Io,
    arena: Allocator,
    environment: *const std.process.Environ.Map,
    working_dir: []const u8,
    name: []const u8,
) Allocator.Error!?[]const u8 {
    assert(name.len > 0);
    assert(std.fs.path.isAbsolute(working_dir));
    const search_path = environment.get("PATH") orelse return null;
    var directories = std.mem.splitScalar(u8, search_path, std.fs.path.delimiter);
    while (directories.next()) |directory| {
        const candidate = try std.fs.path.resolve(arena, &.{ working_dir, directory, name });
        if (is_runnable_file(io, candidate)) {
            return candidate;
        }
    }
    return null;
}

//
// Reports whether the absolute `path` is a file smk may run. Any failure to look at it means it
// is not one, as a shell passes over a PATH entry it cannot use.
//
fn is_runnable_file(io: Io, path: []const u8) bool {
    Io.Dir.accessAbsolute(io, path, .{ .execute = true }) catch return false;
    const stat = Io.Dir.cwd().statFile(io, path, .{}) catch return false;
    return stat.kind != .directory;
}

//
// One entry of the list wait_for_output hands poll. Windows has no poll, so there it holds nothing.
//
pub const PollEntry = switch (builtin.os.tag) {
    .windows => void,
    else => posix.pollfd,
};

//
// Waits up to `timeout_ms` for output from any of `processes` whose output has not ended, then
// copies what each that has some has waiting, up to reads_per_pass_max reads. With no output to
// wait for it waits the whole time, so the lane runner still paces itself.
//
pub fn wait_for_output(
    io: Io,
    processes: []const *RunningProcess,
    poll_fds: []PollEntry,
    timeout_ms: i32,
) !void {
    assert(poll_fds.len >= processes.len);
    assert(timeout_ms >= 0);
    if (windows_process.is_windows) {
        return wait_for_output_windows(io, processes, timeout_ms);
    }

    var poll_count: usize = 0;
    for (processes) |process| {
        if (process.is_output_ended) {
            continue;
        }
        poll_fds[poll_count] = .{
            .fd = process.output.handle,
            .events = posix.POLL.IN,
            .revents = 0,
        };
        poll_count += 1;
    }
    _ = try posix.poll(poll_fds[0..poll_count], timeout_ms);

    var poll_index: usize = 0;
    for (processes) |process| {
        if (process.is_output_ended) {
            continue;
        }
        const revents = poll_fds[poll_index].revents;
        poll_index += 1;
        if (revents != 0) {
            try copy_waiting_output(io, process, reads_per_pass_max);
        }
    }
    assert(poll_index == poll_count);
}

//
// Waits up to `timeout_ms` for output from any of `processes` whose output has not ended, as
// wait_for_output does on Windows, where a pipe cannot be waited on: it looks at every pipe each
// millisecond until one has output or has ended.
//
fn wait_for_output_windows(
    io: Io,
    processes: []const *RunningProcess,
    timeout_ms: i32,
) !void {
    const deadline = Io.Timestamp.now(io, .awake).addDuration(.fromMilliseconds(timeout_ms));
    //
    // Each look but the last sleeps at least a millisecond, so the looks end by the deadline.
    //
    const looks_max: u32 = @intCast(timeout_ms);
    var look_count: u32 = 0;
    while (look_count <= looks_max) : (look_count += 1) {
        var is_any_ready = false;
        for (processes) |process| {
            if (process.is_output_ended) {
                continue;
            }
            if (try is_output_ready(process)) {
                is_any_ready = true;
                try copy_waiting_output(io, process, reads_per_pass_max);
            }
        }
        if (is_any_ready) {
            return;
        }
        if (Io.Timestamp.now(io, .awake).nanoseconds >= deadline.nanoseconds) {
            return;
        }
        try io.sleep(.fromMilliseconds(1), .awake);
    }
}

//
// Reports whether a read from a job's pipe would return at once: it has output waiting, or every
// writer has closed it.
//
fn is_output_ready(process: *const RunningProcess) !bool {
    if (windows_process.is_windows) {
        const waiting = try windows_process.waiting_bytes(process.output.handle) orelse {
            return true;
        };
        return waiting > 0;
    }
    var poll_fds = [_]posix.pollfd{
        .{
            .fd = process.output.handle,
            .events = posix.POLL.IN,
            .revents = 0,
        },
    };
    return try posix.poll(&poll_fds, 0) > 0;
}

//
// Copies reads from a job's pipe, which poll has reported ready, while more is waiting, up to
// `reads_max`. Each read after the first is made only when poll reports output waiting.
//
pub fn copy_waiting_output(
    io: Io,
    process: *RunningProcess,
    reads_max: u32,
) !void {
    assert(reads_max >= 1);
    var read_index: u32 = 0;
    while (read_index < reads_max) : (read_index += 1) {
        try copy_one_read(io, process);
        if (process.is_output_ended) {
            return;
        }
        if (!try is_output_ready(process)) {
            return;
        }
    }
}

//
// Makes one read from a job's pipe, which poll has reported ready, and writes what it got to the
// log and to the process's `echo`. A read of nothing means every writer has closed the pipe.
//
fn copy_one_read(io: Io, process: *RunningProcess) !void {
    assert(!process.is_output_ended);
    var buffer: [read_buffer_bytes]u8 = undefined;
    const count = try read_output(process.output.handle, &buffer);
    if (count == 0) {
        process.is_output_ended = true;
        return;
    }
    process.read_count += 1;
    try process.log_file.writeStreamingAll(io, buffer[0..count]);
    if (process.echo) |writer| {
        try writer.writeAll(buffer[0..count]);
    }
}

//
// Reads what is waiting in a job's pipe into `buffer`, returning zero once every writer has closed
// it.
//
fn read_output(output: Io.File.Handle, buffer: []u8) !usize {
    if (windows_process.is_windows) {
        return windows_process.read_output(output, buffer);
    }
    return posix.read(output, buffer);
}

//
// Closes a job's pipe and log once smk is done with it, and on Windows its process and job object.
//
pub fn close_process(io: Io, process: *RunningProcess) void {
    process.output.close(io);
    process.log_file.close(io);
    if (windows_process.is_windows) {
        windows_process.close(process.pid);
        windows_process.close(process.job);
    }
}

//
// Returns how a job's main process ended, or null while it runs, on Windows, where smk asks each
// job's process rather than reaping whichever child has exited.
//
pub fn exit_status_if_ended(process: *const RunningProcess) !?lane_scheduler.ExitStatus {
    comptime assert(windows_process.is_windows);
    const exit_code = try windows_process.exit_code_if_ended(process.pid) orelse return null;
    return .{
        .exited = exit_code,
    };
}

//
// A child of smk's that has exited and been reaped.
//
pub const Reaped = struct {
    //
    // Its pid: a job's main process, or a process a job left behind that smk adopted as subreaper.
    //
    pid: posix.pid_t,
    //
    // How it ended.
    //
    exit_status: lane_scheduler.ExitStatus,
};

//
// The error a system call smk cannot carry on without returns.
//
pub const SystemCallError = error{SystemCallFailed};

//
// Turns the errno of a system call that must work into an error when it did not.
//
pub fn check_result(errno: posix.E) SystemCallError!void {
    if (errno != .SUCCESS) {
        return SystemCallError.SystemCallFailed;
    }
}

//
// Reaps one of smk's children that has exited, returning which and how it ended, or null when
// none has. Having no children at all is not a failure; it only means none has exited.
//
pub fn reap_any_child() SystemCallError!?Reaped {
    var status: c_int = 0;
    const result = std.c.waitpid(-1, &status, std.c.W.NOHANG);
    if (result <= 0) {
        try check_wait_result(std.c.errno(result));
        return null;
    }
    const raw_status: u32 = @bitCast(status);
    if (std.c.W.IFEXITED(raw_status)) {
        return .{
            .pid = result,
            .exit_status = .{ .exited = std.c.W.EXITSTATUS(raw_status) },
        };
    }
    //
    // smk does not ask waitpid about stopped children, so a child it reports has exited or was
    // killed by a signal.
    //
    assert(std.c.W.IFSIGNALED(raw_status));
    return .{
        .pid = result,
        .exit_status = .{ .signaled = @intFromEnum(std.c.W.TERMSIG(raw_status)) },
    };
}

//
// Checks the errno of a waitpid that reaped nothing: none, or ECHILD for no children, is fine.
//
pub fn check_wait_result(errno: posix.E) SystemCallError!void {
    if (errno == .CHILD) {
        return;
    }
    try check_result(errno);
}

//
// The error a signal returns when the system refuses it for a reason other than there being no
// live process to take it.
//
pub const SignalError = error{SignalRefused};

//
// Turns the result of kill(2) into whether a live process took the signal.
//
// ESRCH means no process is left. EPERM means smk may not signal the process, or any process in
// the group: one of another user, which a job's process can become only through a setuid program
// such as sudo, or on macOS a group whose processes have exited but are not yet reaped. Either way
// no process smk can reach took the signal, so both count as not taken; process-scan.zig is what
// finds out whether such a process is alive. Anything else is a fault smk reports.
//
pub fn signal_result(errno: posix.E) SignalError!bool {
    switch (errno) {
        .SUCCESS => return true,
        .SRCH, .PERM => return false,
        else => return SignalError.SignalRefused,
    }
}

//
// Sends `signal` to every process in the job's group. A group with no live process left needs no
// signal, as its main process is reaped on the next pass of the lane runner.
//
pub fn signal_group(pid: posix.pid_t, signal: lane_scheduler.Signal) SignalError!void {
    assert(pid > 0);
    var signal_number: posix.SIG = .TERM;
    if (signal == .kill) {
        signal_number = .KILL;
    }
    _ = try signal_result(std.c.errno(std.c.kill(-pid, signal_number)));
}

//
// Kills every process still in the job's group after its main process was reaped, and reports
// whether there were any.
//
pub fn kill_leftovers(pid: posix.pid_t) SignalError!bool {
    assert(pid > 0);
    return signal_result(std.c.errno(std.c.kill(-pid, .KILL)));
}

//
// Kills one process, and reports whether it was still alive to be killed.
//
pub fn kill_process(pid: posix.pid_t) SignalError!bool {
    assert(pid > 0);
    return signal_result(std.c.errno(std.c.kill(pid, .KILL)));
}

//
// Raises smk's limit on open files, when it is too low, to what `lanes` jobs at once need: each
// holds its output pipe and its log open. macOS starts programs with a limit of 256, which a run
// with many lanes would reach.
//
pub fn raise_open_file_limit(lanes: u32) !void {
    //
    // Windows has no such limit on the handles a program holds.
    //
    if (windows_process.is_windows) {
        return;
    }
    var limits = try posix.getrlimit(.NOFILE);
    limits.cur = wanted_open_files(limits.cur, limits.max, lanes);
    try posix.setrlimit(.NOFILE, limits);
}

//
// The open files smk needs beyond its jobs': standard streams, directories it reads and the
// /proc files a scan opens one at a time.
//
const base_open_files = 64;

//
// Returns the limit on open files smk sets: `current` when it is enough for `lanes` jobs,
// otherwise what they need, up to the `hard` limit.
//
pub fn wanted_open_files(current: posix.rlim_t, hard: posix.rlim_t, lanes: u32) posix.rlim_t {
    const needed: posix.rlim_t = @as(posix.rlim_t, lanes) * 2 + base_open_files;
    if (current >= needed) {
        return current;
    }
    return @min(needed, hard);
}

test {
    _ = @import("process-group.test.zig");
}
