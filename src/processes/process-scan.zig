//
// Finds the processes a job left behind, by looking at every process of smk's user, and kills
// them.
//
// - A process that left the job's process group, such as one started with `setsid` or by a
//   program that turns itself into a daemon, keeps the environment the job started it with, so it
//   is found by an entry only that job's processes have: the test's SMK_TEST_DIR, or for setup.sh
//   and teardown.sh, which never run beside tests, the run's SMK_RUN_DIR.
// - On Linux smk is a subreaper: a process whose parent exits becomes smk's child rather than
//   init's. A process that also cleared its environment is still found at the end of the run, as
//   a child of smk's that is not a job.
// - A process group is alive while a process in it is alive; a zombie, which has exited and waits
//   only to be reaped, does not count.
//
// Linux lists processes, their environments and their states in /proc. macOS gives environments
// through sysctl, and for a group reports only whether it has a process smk may signal.
//

const std = @import("std");
const builtin = @import("builtin");
const process_group = @import("process-group.zig");

const assert = std.debug.assert;
const posix = std.posix;
const Allocator = std.mem.Allocator;
const Io = std.Io;

//
// The most times kill_matching_processes looks for processes. Each look after the first finds
// only processes started while the one before was killing, so a few looks always end it; the
// limit stops a process that forks faster than smk kills from holding smk forever.
//
pub const scan_rounds_max = 16;

//
// The error for a /proc stat line the kernel never gives.
//
pub const ParseError = error{MalformedProcStat};

//
// The error a failed process listing returns.
//
pub const ListError = error{ProcessListFailed};

//
// Which processes a scan looks for. None of them is ever smk itself.
//
pub const Query = union(enum) {
    //
    // Processes whose environment holds this entry, `NAME=value`.
    //
    tag: []const u8,
    //
    // Live processes in this process group.
    //
    group: posix.pid_t,
    //
    // Live processes whose parent is this process.
    //
    children_of: posix.pid_t,
};

//
// What kill_matching_processes found.
//
pub const KillResult = struct {
    //
    // Whether any process matched.
    //
    is_any_found: bool = false,
    //
    // Whether a matching process was still there after the last attempt to kill it, which
    // happens to a process smk may not signal, such as one started through sudo.
    //
    is_any_left: bool = false,
};

//
// How long, in milliseconds, kill_matching_processes waits after killing before it looks again,
// so a killed process has time to die.
//
const kill_settle_ms = 10;

//
// What a process's /proc stat file holds about it.
//
pub const ProcStat = struct {
    //
    // Its state letter: `Z` for a zombie, `X` for one being removed.
    //
    state: u8,
    //
    // Its parent's pid.
    //
    parent: posix.pid_t,
    //
    // Its process group.
    //
    group: posix.pid_t,
};

//
// Makes smk the parent of every process its jobs leave behind when their parents exit, on Linux,
// so the final sweep finds them and smk reaps them. macOS has no such setting.
//
pub fn become_subreaper() process_group.SystemCallError!void {
    if (builtin.os.tag == .linux) {
        const set_child_subreaper = 36;
        const result = std.c.prctl(set_child_subreaper, @as(c_ulong, 1));
        try process_group.check_result(std.c.errno(result));
    }
}

//
// Kills every process `query` matches, and reports whether there were any and whether any
// survived. Allocates from `gpa` and frees it all.
//
pub fn kill_matching_processes(io: Io, gpa: Allocator, query: Query) !KillResult {
    var found: std.ArrayList(posix.pid_t) = .empty;
    defer found.deinit(gpa);

    //
    // Each round looks, then kills what it found. A look after the last round's kill decides
    // whether any process survived.
    //
    var result: KillResult = .{};
    var round: u32 = 0;
    while (true) : (round += 1) {
        found.clearRetainingCapacity();
        try find_processes(io, gpa, query, &found);
        result.is_any_left = found.items.len > 0;
        if (!result.is_any_left or round == scan_rounds_max) {
            break;
        }
        result.is_any_found = true;
        for (found.items) |pid| {
            _ = try process_group.kill_process(pid);
        }
        try io.sleep(.fromMilliseconds(kill_settle_ms), .awake);
    }
    assert(round <= scan_rounds_max);
    return result;
}

//
// Sends `signal` to every process `query` matches. Allocates from `gpa` and frees it all.
//
pub fn signal_matching_processes(io: Io, gpa: Allocator, query: Query, signal: posix.SIG) !void {
    var found: std.ArrayList(posix.pid_t) = .empty;
    defer found.deinit(gpa);
    try find_processes(io, gpa, query, &found);
    for (found.items) |pid| {
        _ = try process_group.signal_result(std.c.errno(std.c.kill(pid, signal)));
    }
}

//
// Returns the pids of the processes `query` matches, allocated from `arena`.
//
pub fn list_matching_processes(io: Io, arena: Allocator, query: Query) ![]posix.pid_t {
    var found: std.ArrayList(posix.pid_t) = .empty;
    try find_processes(io, arena, query, &found);
    return found.items;
}

//
// Reports whether any process matches `query`. Allocates from `gpa` and frees it all.
//
pub fn is_any_matching(io: Io, gpa: Allocator, query: Query) !bool {
    var found: std.ArrayList(posix.pid_t) = .empty;
    defer found.deinit(gpa);
    try find_processes(io, gpa, query, &found);
    return found.items.len > 0;
}

//
// Appends to `found` the pid of every process `query` matches, other than smk.
//
fn find_processes(
    io: Io,
    gpa: Allocator,
    query: Query,
    found: *std.ArrayList(posix.pid_t),
) !void {
    const own_pid = std.c.getpid();
    //
    // Signal 0 checks a group without a scan: a group with no process at all, not even a zombie,
    // is refused with ESRCH. Only a group that exists needs the scan, which leaves zombies out.
    //
    if (query == .group) {
        const result = std.c.kill(-query.group, @enumFromInt(0));
        if (!try group_exists_result(std.c.errno(result))) {
            return;
        }
    }
    switch (builtin.os.tag) {
        .linux => try scan_proc_directory(io, gpa, "/proc", query, own_pid, found),
        .macos => try scan_macos_processes(gpa, query, own_pid, found),
        else => @compileError("smk finds processes on Linux and macOS only"),
    }
}

//
// Turns the errno of signal 0 sent to a process group into whether the group may hold a live
// process. ESRCH means no process is in it. EPERM means smk may not signal a process in it, which
// can be a live process of another user, such as one started through sudo, so it counts as alive.
// On macOS a group whose processes have exited but are not yet reaped is refused the same way;
// their parent reaps them within moments, so the grace period lane-runner.zig waits outlasts them.
//
pub fn group_exists_result(errno: posix.E) process_group.SignalError!bool {
    switch (errno) {
        .SUCCESS, .PERM => return true,
        .SRCH => return false,
        else => return process_group.SignalError.SignalRefused,
    }
}

//
// Appends to `found` the pid of every process listed in the /proc layout at `proc_path` that
// `query` matches, other than `own_pid`. A process that has ended, or that belongs to another
// user and so cannot be one of smk's, is passed over.
//
pub fn scan_proc_directory(
    io: Io,
    gpa: Allocator,
    proc_path: []const u8,
    query: Query,
    own_pid: posix.pid_t,
    found: *std.ArrayList(posix.pid_t),
) !void {
    assert(std.fs.path.isAbsolute(proc_path));
    var proc_dir = try Io.Dir.openDirAbsolute(io, proc_path, .{
        .iterate = true,
    });
    defer proc_dir.close(io);

    var iterator = proc_dir.iterate();
    while (try iterator.next(io)) |entry| {
        if (!is_process_id(entry.name)) {
            continue;
        }
        const pid = try std.fmt.parseInt(posix.pid_t, entry.name, 10);
        if (pid == own_pid) {
            continue;
        }
        var file_name: []const u8 = "stat";
        if (query == .tag) {
            file_name = "environ";
        }
        const contents = try read_proc_file(io, gpa, proc_dir, entry.name, file_name) orelse {
            continue;
        };
        defer gpa.free(contents);
        if (try is_proc_match(query, contents)) {
            try found.append(gpa, pid);
        }
    }
}

//
// Reports whether a process whose /proc `environ` or `stat` file, as `query` needs, holds
// `contents`, matches `query`.
//
pub fn is_proc_match(query: Query, contents: []const u8) ParseError!bool {
    switch (query) {
        .tag => |tag| return has_entry(contents, tag),
        .group => |group| {
            const stat = try parse_proc_stat(contents);
            return is_live_state(stat.state) and stat.group == group;
        },
        .children_of => |parent| {
            const stat = try parse_proc_stat(contents);
            return is_live_state(stat.state) and stat.parent == parent;
        },
    }
}

//
// Reads `file_name` in the /proc directory of process `pid_name`, or returns null when the process
// has ended or belongs to another user. /proc reports a size of zero for every file, so the file is
// read to its end rather than to its size.
//
// The file is opened and read with openat(2) and read(2) themselves, because a process that exits
// while its file is opened or read makes them fail with ESRCH, which means only that the process
// has ended.
//
fn read_proc_file(
    io: Io,
    gpa: Allocator,
    proc_dir: Io.Dir,
    pid_name: []const u8,
    file_name: []const u8,
) !?[]u8 {
    const path = try std.fs.path.joinZ(gpa, &.{ pid_name, file_name });
    defer gpa.free(path);
    const handle = std.c.openat(proc_dir.handle, path, .{
        .ACCMODE = .RDONLY,
        .CLOEXEC = true,
    });
    if (handle < 0) {
        return try open_failure_result(std.c.errno(handle));
    }
    const file: Io.File = .{
        .handle = handle,
        .flags = .{
            .nonblocking = false,
        },
    };
    defer file.close(io);

    var contents: std.ArrayList(u8) = .empty;
    defer contents.deinit(gpa);
    var chunk: [4096]u8 = undefined;
    while (true) {
        const count = std.c.read(file.handle, &chunk, chunk.len);
        if (count < 0) {
            return try read_failure_result(std.c.errno(count));
        }
        if (count == 0) {
            break;
        }
        try contents.appendSlice(gpa, chunk[0..@intCast(count)]);
    }
    return try contents.toOwnedSlice(gpa);
}

//
// The error an open or a read of a /proc file gives when it fails for a reason other than the
// process having ended or belonging to another user.
//
pub const ReadError = error{ ProcOpenFailed, ProcReadFailed };

//
// Turns the errno of a failed /proc open into its result: null when the process has ended
// (ENOENT, or ESRCH while it exits) or belongs to another user (EACCES, EPERM), otherwise an
// error.
//
pub fn open_failure_result(errno: posix.E) ReadError!?[]u8 {
    switch (errno) {
        .NOENT, .SRCH, .ACCES, .PERM => return null,
        else => return ReadError.ProcOpenFailed,
    }
}

//
// Turns the errno of a failed /proc read into its result: null, meaning the process ended while
// it was read (ESRCH), or an error.
//
pub fn read_failure_result(errno: posix.E) ReadError!?[]u8 {
    if (errno == .SRCH) {
        return null;
    }
    return ReadError.ProcReadFailed;
}

//
// Reads the state, parent and process group from a /proc stat line: `pid (name) S parent group
// ...`. The name can hold spaces and parentheses, so the fields are read after its last `)`.
//
pub fn parse_proc_stat(text: []const u8) ParseError!ProcStat {
    const name_end = std.mem.lastIndexOfScalar(u8, text, ')') orelse {
        return ParseError.MalformedProcStat;
    };
    var fields = std.mem.tokenizeScalar(u8, text[name_end + 1 ..], ' ');
    const state = fields.next() orelse return ParseError.MalformedProcStat;
    const parent = fields.next() orelse return ParseError.MalformedProcStat;
    const group = fields.next() orelse return ParseError.MalformedProcStat;
    if (state.len != 1) {
        return ParseError.MalformedProcStat;
    }
    return .{
        .state = state[0],
        .parent = std.fmt.parseInt(posix.pid_t, parent, 10) catch {
            return ParseError.MalformedProcStat;
        },
        .group = std.fmt.parseInt(posix.pid_t, group, 10) catch {
            return ParseError.MalformedProcStat;
        },
    };
}

//
// Reports whether a /proc state letter is a process still running: not a zombie (`Z`) and not one
// being removed (`X`, or `x` on older kernels).
//
pub fn is_live_state(state: u8) bool {
    return state != 'Z' and state != 'X' and state != 'x';
}

//
// Appends to `found` the children of smk's own process, read from the `children` file of each of
// its threads under `proc_path`, which is `/proc` outside the tests. Returns false when a file
// cannot be read, as on a kernel built without them, and on macOS, which has none, so the caller
// looks at every process instead.
//
pub fn list_own_children(
    io: Io,
    gpa: Allocator,
    proc_path: []const u8,
    found: *std.ArrayList(posix.pid_t),
) !bool {
    if (builtin.os.tag != .linux) {
        return false;
    }
    const tasks_path = try std.fs.path.join(gpa, &.{ proc_path, "self", "task" });
    defer gpa.free(tasks_path);
    var tasks_dir = Io.Dir.openDirAbsolute(io, tasks_path, .{ .iterate = true }) catch return false;
    defer tasks_dir.close(io);
    var iterator = tasks_dir.iterate();
    while (try iterator.next(io)) |entry| {
        if (!is_process_id(entry.name)) {
            continue;
        }
        const contents = try read_proc_file(io, gpa, tasks_dir, entry.name, "children") orelse {
            return false;
        };
        defer gpa.free(contents);
        try append_pid_list(gpa, contents, found);
    }
    return true;
}

//
// Appends to `found` each pid in `text`, a list of pids each followed by a space, as a `children`
// file holds them.
//
pub fn append_pid_list(
    gpa: Allocator,
    text: []const u8,
    found: *std.ArrayList(posix.pid_t),
) !void {
    var pids = std.mem.tokenizeAny(u8, text, " \n");
    while (pids.next()) |pid_text| {
        try found.append(gpa, try std.fmt.parseInt(posix.pid_t, pid_text, 10));
    }
}

//
// Reports whether `name` is a /proc entry for a process: digits only, and not too many for a pid.
//
pub fn is_process_id(name: []const u8) bool {
    if (name.len == 0 or name.len > 9) {
        return false;
    }
    for (name) |name_char| {
        if (!std.ascii.isDigit(name_char)) {
            return false;
        }
    }
    return true;
}

//
// Reports whether `block`, strings ended by zero bytes, holds the string `entry` exactly. Every
// string is compared, so on macOS, where the arguments come before the environment and the two
// cannot be told apart when an argument is empty, the environment is always searched.
//
pub fn has_entry(block: []const u8, entry: []const u8) bool {
    assert(entry.len > 0);
    var strings = std.mem.splitScalar(u8, block, 0);
    while (strings.next()) |candidate| {
        if (std.mem.eql(u8, candidate, entry)) {
            return true;
        }
    }
    return false;
}

//
// libproc's list of every process on macOS, part of the system library smk links.
//
extern "c" fn proc_listallpids(buffer: ?*anyopaque, buffer_bytes: c_int) c_int;

//
// sysctl's name for the kernel's settings, CTL_KERN in macOS's <sys/sysctl.h>.
//
const ctl_kern = 1;
//
// sysctl's name, under ctl_kern, for the most bytes a process's arguments and environment take:
// KERN_ARGMAX.
//
const kern_argmax = 8;
//
// sysctl's name, under ctl_kern, for one process's arguments and environment: KERN_PROCARGS2.
//
const kern_procargs2 = 49;

//
// Appends to `found` the pid of every macOS process `query` matches, other than `own_pid`.
//
// find_processes has already sent the group signal 0, so a group that gets here may hold a live
// process, and macOS gives no way to look at the states of another user's processes in it. smk is
// no subreaper on macOS, so the children it has are only its jobs, which have all been reaped by
// the time smk looks.
//
fn scan_macos_processes(
    gpa: Allocator,
    query: Query,
    own_pid: posix.pid_t,
    found: *std.ArrayList(posix.pid_t),
) !void {
    switch (query) {
        .tag => |tag| try scan_macos_environments(gpa, tag, own_pid, found),
        .group => |group| try found.append(gpa, group),
        .children_of => {},
    }
}

//
// Appends to `found` the pid of every macOS process whose arguments and environment hold `tag`,
// other than `own_pid`. A process whose arguments sysctl does not return, such as another user's
// process or one ending as smk looks, is passed over.
//
fn scan_macos_environments(
    gpa: Allocator,
    tag: []const u8,
    own_pid: posix.pid_t,
    found: *std.ArrayList(posix.pid_t),
) !void {
    const pid_count = proc_listallpids(null, 0);
    if (pid_count < 0) {
        return ListError.ProcessListFailed;
    }
    //
    // Room for processes started between the count and the listing.
    //
    const pid_capacity: usize = @as(usize, @intCast(pid_count)) + 256;
    const pids = try gpa.alloc(c_int, pid_capacity);
    defer gpa.free(pids);
    const listed = proc_listallpids(pids.ptr, @intCast(pid_capacity * @sizeOf(c_int)));
    if (listed < 0) {
        return ListError.ProcessListFailed;
    }

    var argument_bytes_max: c_int = 0;
    var argument_bytes_size: usize = @sizeOf(c_int);
    const argmax_name = [_]c_int{ ctl_kern, kern_argmax };
    const argmax_result = std.c.sysctl(
        &argmax_name,
        argmax_name.len,
        &argument_bytes_max,
        &argument_bytes_size,
        null,
        0,
    );
    if (argmax_result != 0) {
        return ListError.ProcessListFailed;
    }
    const arguments = try gpa.alloc(u8, @intCast(argument_bytes_max));
    defer gpa.free(arguments);

    for (pids[0..@intCast(listed)]) |pid| {
        if (pid <= 0 or pid == own_pid) {
            continue;
        }
        var size: usize = arguments.len;
        const procargs_name = [_]c_int{ ctl_kern, kern_procargs2, pid };
        const result = std.c.sysctl(
            &procargs_name,
            procargs_name.len,
            arguments.ptr,
            &size,
            null,
            0,
        );
        //
        // A failure here is about this one process, so it passes the process over rather than
        // stopping the scan. Stopping it failed runs on macOS that had left no process behind.
        //
        if (result != 0) {
            continue;
        }
        //
        // The buffer starts with the argument count, which is not a string.
        //
        if (size > @sizeOf(c_int) and has_entry(arguments[@sizeOf(c_int)..size], tag)) {
            try found.append(gpa, pid);
        }
    }
}

test {
    //
    // The tests use POSIX processes, /proc and signals, which Windows does not have.
    //
    if (builtin.os.tag != .windows) {
        _ = @import("process-scan.test.zig");
    }
}
