//
// Records that smk got SIGINT (Ctrl-C), SIGTERM (a CI job being cancelled), SIGHUP (its terminal
// closed) or SIGQUIT, or that it can no longer write its output, so the lane runner can stop the
// tests, run teardown.sh and report, instead of dying with processes still running. The tests run
// in process groups of their own, so none of these signals reaches them from the terminal.
//
// Windows has no signals: there Ctrl-C, Ctrl-Break and the closing of smk's console set the flag,
// and the tests run with consoles of their own, which none of these reach.
//

const std = @import("std");
const builtin = @import("builtin");
const windows_process = @import("../processes/windows-process.zig");

const posix = std.posix;

//
// Set by the signal handler and read by the lane runner.
//
// A global, because a signal handler receives only the signal number and so cannot be handed a
// pointer to anything. An atomic, because the handler can run between any two instructions of the
// lane runner.
//
var is_interrupted = std.atomic.Value(bool).init(false);

//
// Makes SIGINT, SIGTERM, SIGHUP and SIGQUIT set the interrupt flag instead of ending smk, other
// than one smk was started with ignored.
//
// Also puts SIGCHLD back to its default. A program that ignores SIGCHLD passes that on to the
// programs it starts, and with it ignored the system reaps smk's children itself, so smk could
// never learn how a test ended.
//
pub fn install_interrupt_handlers() void {
    if (windows_process.is_windows) {
        windows_process.install_console_handler(record_console_event);
        return;
    }
    const action: posix.Sigaction = .{
        .handler = .{
            .handler = record_interrupt,
        },
        .mask = posix.sigemptyset(),
        .flags = posix.SA.RESTART,
    };
    install_unless_ignored(.INT, &action);
    install_unless_ignored(.TERM, &action);
    install_unless_ignored(.HUP, &action);
    install_unless_ignored(.QUIT, &action);
    reset_child_signal();
}

//
// Installs `action` for `signal` unless smk was started with the signal ignored, as `nohup`
// starts it with SIGHUP and a shell starts a background job with SIGINT and SIGQUIT. A signal the
// person chose to ignore stays ignored.
//
pub fn install_unless_ignored(signal: posix.SIG, action: *const posix.Sigaction) void {
    var current: posix.Sigaction = undefined;
    posix.sigaction(signal, null, &current);
    const chosen = chosen_action(&current, action);
    posix.sigaction(signal, &chosen, null);
}

//
// Returns `current` when it ignores its signal, otherwise `wanted`.
//
pub fn chosen_action(
    current: *const posix.Sigaction,
    wanted: *const posix.Sigaction,
) posix.Sigaction {
    if (current.handler.handler == posix.SIG.IGN) {
        return current.*;
    }
    return wanted.*;
}

//
// Makes SIGUSR1 set the interrupt flag in the run's process, which gets it when the smk process
// that started it dies.
//
pub fn install_parent_death_handler() void {
    const action: posix.Sigaction = .{
        .handler = .{
            .handler = record_interrupt,
        },
        .mask = posix.sigemptyset(),
        .flags = posix.SA.RESTART,
    };
    posix.sigaction(.USR1, &action, null);
}

//
// Puts SIGCHLD back to its default, so smk's exited children wait for smk to reap them.
//
pub fn reset_child_signal() void {
    const default_action: posix.Sigaction = .{
        .handler = .{
            .handler = posix.SIG.DFL,
        },
        .mask = posix.sigemptyset(),
        .flags = 0,
    };
    posix.sigaction(.CHLD, &default_action, null);
}

//
// Sets the interrupt flag. Runs inside the signal handler, so it does nothing else.
//
fn record_interrupt(_: posix.SIG) callconv(.c) void {
    is_interrupted.store(true, .seq_cst);
}

//
// Sets the interrupt flag for a console event on Windows, and tells Windows smk has dealt with it.
// Windows ends smk anyway a few seconds after its console closes; the run's job object then ends
// the tests.
//
fn record_console_event(_: std.os.windows.DWORD) callconv(.winapi) std.os.windows.BOOL {
    is_interrupted.store(true, .seq_cst);
    return .TRUE;
}

//
// Stops the run as an interrupt does, for a failure smk finds itself, such as losing its output.
//
pub fn request_interrupt() void {
    is_interrupted.store(true, .seq_cst);
}

//
// Stops the run as an interrupt does when `is_wanted`, for a condition smk finds as it starts,
// such as the smk process that started the run having died already.
//
pub fn request_interrupt_if(is_wanted: bool) void {
    if (is_wanted) {
        request_interrupt();
    }
}

//
// Reports whether smk has been interrupted.
//
pub fn is_interrupt_requested() bool {
    return is_interrupted.load(.seq_cst);
}

test {
    //
    // The tests use POSIX signals, which Windows does not have.
    //
    if (builtin.os.tag != .windows) {
        _ = @import("interrupt.test.zig");
    }
}
