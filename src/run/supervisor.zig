//
// On Linux smk runs the suite in a child process of its own. smk becomes a subreaper there, the
// parent of every process its tests leave behind, so it can find and kill them. A process smk
// already had when it started, such as a mock server a CI script started before running smk in
// its place, stays the child of the smk process that started, and so does everything it starts.
// None of them can become the run's, however they start their own processes.
//
// The smk process that started waits for the run and exits with its exit code. It passes on the
// signals that stop a run, so `kill <pid of smk>` stops the run as Ctrl-C does. If it is killed
// outright, with SIGKILL, the run's process gets a signal that stops the run, so no run goes on
// with no one waiting for it.
//

const std = @import("std");
const builtin = @import("builtin");
const process_group = @import("../processes/process-group.zig");
const interrupt = @import("interrupt.zig");

const posix = std.posix;

//
// The run's process, for the signal handler to pass signals on to. A global, because a signal
// handler receives only the signal number.
//
var run_pid = std.atomic.Value(posix.pid_t).init(0);

//
// Starts the run's process. Returns null in the run's process, which goes on to run the suite, and
// the run's exit code in the smk process that started, once the run has ended. On every platform
// other than Linux smk runs the suite itself and gets null.
//
//
// The signals that stop a run are blocked from before the fork until each process has its
// handlers, so one arriving in between waits for them rather than ending either process. The run's
// process unblocks them with unblock_stop_signals once interrupt.zig's handlers are in place.
//
pub fn start_run_process() process_group.SystemCallError!?u8 {
    if (builtin.os.tag != .linux) {
        return null;
    }
    set_stop_signals_blocked(true);
    //
    // A program that ignores SIGCHLD passes that on, and with it ignored the system reaps the
    // run's process itself, so its exit code would be lost.
    //
    interrupt.reset_child_signal();
    const parent_pid = std.c.getpid();
    const pid = std.c.fork();
    try process_group.check_result(result_errno(pid));
    if (pid == 0) {
        try stop_with_parent(parent_pid);
        return null;
    }
    run_pid.store(pid, .seq_cst);
    install_forwarding_handlers();
    set_stop_signals_blocked(false);
    return try wait_for_run(pid);
}

//
// Makes the run's process stop the run, as Ctrl-C does, when the smk process that started it
// dies. The kernel sends SIGUSR1, which smk keeps for this alone, so it works even when smk was
// started with SIGTERM ignored. One that died before this was set is caught by its pid having
// changed.
//
fn stop_with_parent(parent_pid: posix.pid_t) process_group.SystemCallError!void {
    interrupt.install_parent_death_handler();
    const set_parent_death_signal = 1;
    const signal: c_ulong = @intFromEnum(posix.SIG.USR1);
    try process_group.check_result(std.c.errno(std.c.prctl(set_parent_death_signal, signal)));
    interrupt.request_interrupt_if(std.c.getppid() != parent_pid);
}

//
// Lets the stop signals through again in the run's process, once its handlers are installed.
//
pub fn unblock_stop_signals() void {
    //
    // Windows has no signals to block.
    //
    if (builtin.os.tag == .windows) {
        return;
    }
    set_stop_signals_blocked(false);
}

//
// Blocks or unblocks SIGINT, SIGTERM, SIGHUP and SIGQUIT for this process.
//
fn set_stop_signals_blocked(is_blocked: bool) void {
    var signals = posix.sigemptyset();
    posix.sigaddset(&signals, .INT);
    posix.sigaddset(&signals, .TERM);
    posix.sigaddset(&signals, .HUP);
    posix.sigaddset(&signals, .QUIT);
    var how: u32 = posix.SIG.UNBLOCK;
    if (is_blocked) {
        how = posix.SIG.BLOCK;
    }
    posix.sigprocmask(how, &signals, null);
}

//
// Makes SIGINT, SIGTERM, SIGHUP and SIGQUIT go on to the run's process, other than one smk was
// started with ignored. Ctrl-C reaches the run's process from the terminal too, and a second
// interrupt does what the first did.
//
fn install_forwarding_handlers() void {
    const action: posix.Sigaction = .{
        .handler = .{
            .handler = forward_signal,
        },
        .mask = posix.sigemptyset(),
        .flags = posix.SA.RESTART,
    };
    interrupt.install_unless_ignored(.INT, &action);
    interrupt.install_unless_ignored(.TERM, &action);
    interrupt.install_unless_ignored(.HUP, &action);
    interrupt.install_unless_ignored(.QUIT, &action);
}

//
// Sends `signal` to the run's process. Runs inside the signal handler, so it does nothing else.
//
fn forward_signal(signal: posix.SIG) callconv(.c) void {
    _ = std.c.kill(run_pid.load(.seq_cst), signal);
}

//
// Waits for the run's process to end and returns its exit code. One killed by a signal gives 128
// plus the signal's number, as a shell reports it. A wait a signal interrupts is waited again.
//
fn wait_for_run(pid: posix.pid_t) process_group.SystemCallError!u8 {
    var status: c_int = 0;
    while (!try is_wait_done(std.c.waitpid(pid, &status, 0))) {}
    return exit_code_of(@bitCast(status));
}

//
// Turns the result of waitpid into whether the wait is done: a pid means it is, EINTR from a
// signal means waiting again, and any other failure is an error.
//
pub fn is_wait_done(result: c_int) process_group.SystemCallError!bool {
    if (result > 0) {
        return true;
    }
    if (std.c.errno(result) == .INTR) {
        return false;
    }
    return process_group.SystemCallError.SystemCallFailed;
}

//
// Returns the errno of a system call that returned `result`: success for zero or more, and the
// call's errno for a negative result.
//
pub fn result_errno(result: c_int) posix.E {
    if (result >= 0) {
        return .SUCCESS;
    }
    return std.c.errno(result);
}

//
// Turns a waitpid status into an exit code: the code a process exited with, or 128 plus the
// number of the signal that killed it.
//
pub fn exit_code_of(status: u32) u8 {
    if (std.c.W.IFEXITED(status)) {
        return std.c.W.EXITSTATUS(status);
    }
    return @intCast(128 + @as(u32, @intFromEnum(std.c.W.TERMSIG(status))));
}

test {
    //
    // The tests use fork and waitpid statuses, which Windows does not have.
    //
    if (builtin.os.tag != .windows) {
        _ = @import("supervisor.test.zig");
    }
}
