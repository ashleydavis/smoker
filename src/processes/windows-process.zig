//
// Starts, watches and stops a job's processes on Windows, which has no process groups or signals.
// Each job runs in a job object of its own, which every process the job starts joins and cannot
// leave, so smk finds and kills what a test left running by its job object alone. Every job's job
// object sits inside one job object for the whole run, which Windows closes when smk exits, killing
// everything the run started, so no test outlives smk.
//
// smk reads each job's output from an anonymous pipe, which Windows cannot wait on, so it asks the
// pipe how much is waiting before each read and never blocks on one.
//

const std = @import("std");
const builtin = @import("builtin");

const assert = std.debug.assert;
const windows = std.os.windows;
const Allocator = std.mem.Allocator;

const BOOL = windows.BOOL;
const DWORD = windows.DWORD;
const HANDLE = windows.HANDLE;

//
// Whether smk is built for Windows. Everything below is used only when it is.
//
pub const is_windows = builtin.os.tag == .windows;

//
// The job object a run's processes all belong to, on Windows; nothing elsewhere.
//
pub const RunJob = switch (builtin.os.tag) {
    .windows => HANDLE,
    else => void,
};

//
// The job object a job's processes belong to, on Windows; nothing elsewhere.
//
pub const JobHandle = switch (builtin.os.tag) {
    .windows => HANDLE,
    else => void,
};

//
// The exit code a process smk ends gets: STATUS_CONTROL_C_EXIT, the code Windows gives a console
// program ended by Ctrl-C, so a stopped process reads as one that was interrupted.
//
pub const stopped_exit_code: u32 = 0xC000013A;

//
// What starting a job gives smk.
//
pub const Started = struct {
    //
    // The job's main process.
    //
    process: HANDLE,
    //
    // The job object every process the job starts belongs to.
    //
    job: HANDLE,
    //
    // The read end of the pipe the job's stdout and stderr write to.
    //
    output: HANDLE,
};

//
// What start_job needs.
//
pub const StartOptions = struct {
    //
    // The bash program, an absolute path.
    //
    bash_path: []const u8,
    //
    // The script bash runs, an absolute path.
    //
    script_path: []const u8,
    //
    // The directory the script starts in.
    //
    working_dir: []const u8,
    //
    // The script's whole environment.
    //
    environment: *const std.process.Environ.Map,
    //
    // The run's job object, which the job's own job object sits inside.
    //
    run_job: HANDLE,
};

//
// The error a Windows call smk cannot carry on without returns. The run's error report names the
// step smk was on.
//
pub const WindowsError = error{WindowsCallFailed};

//
// Makes the run's job object: when smk exits, for any reason, Windows closes it and kills every
// process in it.
//
pub fn create_run_job() WindowsError!RunJob {
    if (!is_windows) {
        return {};
    }
    const job = CreateJobObjectW(null, null) orelse return WindowsError.WindowsCallFailed;
    errdefer windows.CloseHandle(job);
    var limits = std.mem.zeroes(JobExtendedLimits);
    limits.basic.limit_flags = job_limit_kill_on_job_close;
    try check(SetInformationJobObject(
        job,
        job_extended_limit_information,
        &limits,
        @sizeOf(JobExtendedLimits),
    ));
    return job;
}

//
// Starts `bash <script_path>` in a job object of its own inside the run's, with stdin from NUL
// and stdout and stderr going to one pipe smk reads. The process starts suspended and runs only
// once it is in both job objects, so every process it starts is in them too. It has a console of
// its own that no one sees, so a Ctrl-C typed at smk's console reaches smk alone.
//
pub fn start_job(arena: Allocator, options: *const StartOptions) !Started {
    assert(std.fs.path.isAbsolute(options.bash_path));
    assert(std.fs.path.isAbsolute(options.script_path));

    var inheritable: SecurityAttributes = .{
        .length = @sizeOf(SecurityAttributes),
        .security_descriptor = null,
        .inherit_handle = .TRUE,
    };
    var read_end: HANDLE = undefined;
    var write_end: HANDLE = undefined;
    try check(CreatePipe(&read_end, &write_end, &inheritable, 0));
    errdefer windows.CloseHandle(read_end);
    defer windows.CloseHandle(write_end);
    try check(SetHandleInformation(read_end, handle_flag_inherit, 0));

    const nul_handle = CreateFileW(
        std.unicode.utf8ToUtf16LeStringLiteral("NUL"),
        generic_read,
        file_share_read | file_share_write,
        &inheritable,
        open_existing,
        0,
        null,
    );
    if (nul_handle == windows.INVALID_HANDLE_VALUE) {
        return WindowsError.WindowsCallFailed;
    }
    defer windows.CloseHandle(nul_handle);

    //
    // Only the pipe and NUL go to the new process. Any other handle smk can pass on, such as its
    // own output when that is a pipe a CI job waits on, stays with smk, so a process a test leaves
    // running cannot hold it open.
    //
    var inherited = [_]HANDLE{ write_end, nul_handle };
    //
    // Asked with no list, InitializeProcThreadAttributeList fails, reporting the size it needs.
    //
    var attribute_list_bytes: usize = 0;
    if (!InitializeProcThreadAttributeList(null, 1, 0, &attribute_list_bytes).toBool()) {
        if (windows.GetLastError() != .INSUFFICIENT_BUFFER) {
            return WindowsError.WindowsCallFailed;
        }
    }
    assert(attribute_list_bytes > 0);
    const attribute_list = try arena.alignedAlloc(u8, .of(usize), attribute_list_bytes);
    try check(InitializeProcThreadAttributeList(
        attribute_list.ptr,
        1,
        0,
        &attribute_list_bytes,
    ));
    defer DeleteProcThreadAttributeList(attribute_list.ptr);
    try check(UpdateProcThreadAttribute(
        attribute_list.ptr,
        0,
        proc_thread_attribute_handle_list,
        &inherited,
        @sizeOf(@TypeOf(inherited)),
        null,
        null,
    ));

    var startup_info = std.mem.zeroes(StartupInfoEx);
    startup_info.startup_info.cb = @sizeOf(StartupInfoEx);
    startup_info.startup_info.dwFlags = windows.STARTF_USESTDHANDLES;
    startup_info.startup_info.hStdInput = nul_handle;
    startup_info.startup_info.hStdOutput = write_end;
    startup_info.startup_info.hStdError = write_end;
    startup_info.attribute_list = attribute_list.ptr;

    const command_line = try command_line_of(arena, options.bash_path, options.script_path);
    const working_dir = try std.unicode.wtf8ToWtf16LeAllocZ(arena, options.working_dir);
    const environment_block = try options.environment.createWindowsBlock(arena, .{});
    var information: windows.PROCESS.INFORMATION = undefined;
    try check(CreateProcessW(
        null,
        command_line.ptr,
        null,
        null,
        .TRUE,
        .{
            .create_suspended = true,
            .create_unicode_environment = true,
            .create_no_window = true,
            .extended_startupinfo_present = true,
        },
        environment_block.slice.ptr,
        working_dir.ptr,
        &startup_info,
        &information,
    ));
    defer windows.CloseHandle(information.hThread);
    errdefer end_unstarted_process(information.hProcess);

    const job = CreateJobObjectW(null, null) orelse return WindowsError.WindowsCallFailed;
    errdefer windows.CloseHandle(job);
    try check(AssignProcessToJobObject(options.run_job, information.hProcess));
    try check(AssignProcessToJobObject(job, information.hProcess));
    if (ResumeThread(information.hThread) == resume_thread_failed) {
        return WindowsError.WindowsCallFailed;
    }
    return .{
        .process = information.hProcess,
        .job = job,
        .output = read_end,
    };
}

//
// Ends a process start_job made but could not put in its job objects, which is still suspended and
// so has run no code, and closes its handle. A suspended process smk could not end would wait
// forever with no one to end it, so failing here stops smk.
//
fn end_unstarted_process(process: HANDLE) void {
    if (!TerminateProcess(process, stopped_exit_code).toBool()) {
        std.debug.panic("smk could not end a bash process it failed to start a job in.", .{});
    }
    windows.CloseHandle(process);
}

//
// Builds the command line that runs `script_path` under `bash_path`: each path in double quotes,
// which no Windows path holds.
//
pub fn command_line_of(
    arena: Allocator,
    bash_path: []const u8,
    script_path: []const u8,
) ![:0]u16 {
    assert(std.mem.indexOfScalar(u8, bash_path, '"') == null);
    assert(std.mem.indexOfScalar(u8, script_path, '"') == null);
    const text = try std.fmt.allocPrint(arena, "\"{s}\" \"{s}\"", .{ bash_path, script_path });
    return std.unicode.wtf8ToWtf16LeAllocZ(arena, text);
}

//
// Returns how many bytes are waiting in a job's pipe, or null when every writer has closed it and
// nothing is left to read.
//
pub fn waiting_bytes(output: HANDLE) WindowsError!?u32 {
    var available: DWORD = 0;
    if (PeekNamedPipe(output, null, 0, null, &available, null).toBool()) {
        return available;
    }
    if (windows.GetLastError() == .BROKEN_PIPE) {
        return null;
    }
    return WindowsError.WindowsCallFailed;
}

//
// Reads what is waiting in a job's pipe into `buffer` and returns how many bytes it read: zero
// when every writer has closed the pipe.
//
pub fn read_output(output: HANDLE, buffer: []u8) WindowsError!usize {
    assert(buffer.len > 0);
    var count: DWORD = 0;
    const capacity: DWORD = @intCast(@min(buffer.len, std.math.maxInt(DWORD)));
    if (ReadFile(output, buffer.ptr, capacity, &count, null).toBool()) {
        return count;
    }
    if (windows.GetLastError() == .BROKEN_PIPE) {
        return 0;
    }
    return WindowsError.WindowsCallFailed;
}

//
// Returns the exit code of a job's main process, or null while it runs.
//
pub fn exit_code_if_ended(process: HANDLE) WindowsError!?u32 {
    switch (WaitForSingleObject(process, 0)) {
        wait_object_0 => {},
        wait_timeout => return null,
        else => return WindowsError.WindowsCallFailed,
    }
    var exit_code: DWORD = 0;
    try check(GetExitCodeProcess(process, &exit_code));
    return exit_code;
}

//
// Returns how many processes in `job` are still running.
//
pub fn active_process_count(job: HANDLE) WindowsError!u32 {
    var accounting = std.mem.zeroes(JobAccounting);
    try check(QueryInformationJobObject(
        job,
        job_basic_accounting_information,
        &accounting,
        @sizeOf(JobAccounting),
        null,
    ));
    return accounting.active_processes;
}

//
// Ends every process in `job` and reports whether there were any.
//
pub fn terminate_job(job: HANDLE) WindowsError!bool {
    const count = try active_process_count(job);
    if (count == 0) {
        return false;
    }
    try check(TerminateJobObject(job, stopped_exit_code));
    return true;
}

//
// Closes a handle smk is done with.
//
pub fn close(handle: HANDLE) void {
    windows.CloseHandle(handle);
}

//
// Makes Ctrl-C, Ctrl-Break and the closing of smk's console call `handler`, which returns TRUE to
// say it has dealt with the event, instead of ending smk.
//
pub fn install_console_handler(handler: *const fn (DWORD) callconv(.winapi) BOOL) void {
    if (!SetConsoleCtrlHandler(handler, .TRUE).toBool()) {
        //
        // SetConsoleCtrlHandler fails only for a bad argument, and smk passes a real function.
        //
        unreachable;
    }
}

//
// The size of smk's console window, as rows and columns.
//
pub const ConsoleSize = struct {
    //
    // How many lines it shows.
    //
    rows: u16,
    //
    // How many characters each line shows.
    //
    columns: u16,
};

//
// Returns the size of the console smk's output goes to, or null when it goes to something else,
// such as the pipe a terminal like mintty gives a program.
//
pub fn console_size() ?ConsoleSize {
    const output = GetStdHandle(std_output_handle) orelse return null;
    var info: ConsoleScreenBufferInfo = undefined;
    if (!GetConsoleScreenBufferInfo(output, &info).toBool()) {
        return null;
    }
    const columns = @as(i32, info.window.right) - info.window.left + 1;
    const rows = @as(i32, info.window.bottom) - info.window.top + 1;
    if (columns <= 0 or rows <= 0) {
        return null;
    }
    return .{
        .rows = @intCast(rows),
        .columns = @intCast(columns),
    };
}

//
// Makes smk's console act on the escape codes the live view writes, which a Windows console does
// only when asked, and reports whether the output acts on them. Output that is not a console, such
// as the pipe mintty gives a program, acts on them already. A console too old to know the setting
// refuses it, and smk then writes its output as it would to a file.
//
pub fn enable_escape_codes() bool {
    const output = GetStdHandle(std_output_handle) orelse return false;
    var mode: DWORD = 0;
    if (!GetConsoleMode(output, &mode).toBool()) {
        return true;
    }
    return SetConsoleMode(output, mode | enable_virtual_terminal_processing).toBool();
}

//
// Turns a Windows call's result into an error when it failed.
//
fn check(result: BOOL) WindowsError!void {
    if (!result.toBool()) {
        return WindowsError.WindowsCallFailed;
    }
}

//
// JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE: kills the job's processes when its last handle closes.
//
const job_limit_kill_on_job_close: DWORD = 0x2000;

//
// JobObjectBasicAccountingInformation, for QueryInformationJobObject.
//
const job_basic_accounting_information: c_int = 1;

//
// JobObjectExtendedLimitInformation, for SetInformationJobObject.
//
const job_extended_limit_information: c_int = 9;

//
// HANDLE_FLAG_INHERIT, for SetHandleInformation.
//
const handle_flag_inherit: DWORD = 1;

//
// GENERIC_READ, for CreateFileW.
//
const generic_read: DWORD = 0x80000000;

//
// FILE_SHARE_READ, for CreateFileW.
//
const file_share_read: DWORD = 1;

//
// FILE_SHARE_WRITE, for CreateFileW.
//
const file_share_write: DWORD = 2;

//
// OPEN_EXISTING, for CreateFileW.
//
const open_existing: DWORD = 3;

//
// PROC_THREAD_ATTRIBUTE_HANDLE_LIST: the handles a new process inherits.
//
const proc_thread_attribute_handle_list: usize = 0x20002;

//
// What ResumeThread returns when it fails: (DWORD)-1.
//
const resume_thread_failed: DWORD = std.math.maxInt(DWORD);

//
// WAIT_OBJECT_0: the process has ended.
//
const wait_object_0: DWORD = 0;

//
// WAIT_TIMEOUT: the process still runs.
//
const wait_timeout: DWORD = 0x102;

//
// STD_OUTPUT_HANDLE, for GetStdHandle: (DWORD)-11.
//
const std_output_handle: DWORD = @bitCast(@as(i32, -11));

//
// ENABLE_VIRTUAL_TERMINAL_PROCESSING, for SetConsoleMode.
//
const enable_virtual_terminal_processing: DWORD = 4;

//
// SECURITY_ATTRIBUTES.
//
const SecurityAttributes = extern struct {
    length: DWORD,
    security_descriptor: ?*anyopaque,
    inherit_handle: BOOL,
};

//
// STARTUPINFOEXW: STARTUPINFOW with the list of attributes the process starts with.
//
const StartupInfoEx = extern struct {
    startup_info: windows.STARTUPINFOW,
    attribute_list: ?*anyopaque,
};

//
// JOBOBJECT_BASIC_LIMIT_INFORMATION.
//
const JobBasicLimits = extern struct {
    per_process_user_time_limit: i64,
    per_job_user_time_limit: i64,
    limit_flags: DWORD,
    minimum_working_set_size: usize,
    maximum_working_set_size: usize,
    active_process_limit: DWORD,
    affinity: usize,
    priority_class: DWORD,
    scheduling_class: DWORD,
};

//
// IO_COUNTERS.
//
const IoCounters = extern struct {
    read_operation_count: u64,
    write_operation_count: u64,
    other_operation_count: u64,
    read_transfer_count: u64,
    write_transfer_count: u64,
    other_transfer_count: u64,
};

//
// JOBOBJECT_EXTENDED_LIMIT_INFORMATION.
//
const JobExtendedLimits = extern struct {
    basic: JobBasicLimits,
    io_info: IoCounters,
    process_memory_limit: usize,
    job_memory_limit: usize,
    peak_process_memory_used: usize,
    peak_job_memory_used: usize,
};

//
// JOBOBJECT_BASIC_ACCOUNTING_INFORMATION.
//
const JobAccounting = extern struct {
    total_user_time: i64,
    total_kernel_time: i64,
    this_period_total_user_time: i64,
    this_period_total_kernel_time: i64,
    total_page_fault_count: DWORD,
    total_processes: DWORD,
    active_processes: DWORD,
    total_terminated_processes: DWORD,
};

//
// SMALL_RECT.
//
const SmallRect = extern struct {
    left: i16,
    top: i16,
    right: i16,
    bottom: i16,
};

//
// CONSOLE_SCREEN_BUFFER_INFO.
//
const ConsoleScreenBufferInfo = extern struct {
    size: windows.COORD,
    cursor_position: windows.COORD,
    attributes: u16,
    window: SmallRect,
    maximum_window_size: windows.COORD,
};

//
// Starts a process, here with the attribute list that limits the handles it inherits.
//
extern "kernel32" fn CreateProcessW(
    application_name: ?windows.LPCWSTR,
    command_line: ?windows.LPWSTR,
    process_attributes: ?*SecurityAttributes,
    thread_attributes: ?*SecurityAttributes,
    inherit_handles: BOOL,
    creation_flags: windows.CreateProcessFlags,
    environment: ?[*:0]const u16,
    current_directory: ?windows.LPCWSTR,
    startup_info: *StartupInfoEx,
    process_information: *windows.PROCESS.INFORMATION,
) callconv(.winapi) BOOL;

//
// Makes a job object: a set of processes that every process started from one of them joins.
//
extern "kernel32" fn CreateJobObjectW(
    attributes: ?*SecurityAttributes,
    name: ?windows.LPCWSTR,
) callconv(.winapi) ?HANDLE;

//
// Sets a job object's limits, for the run's job object to end its processes when it closes.
//
extern "kernel32" fn SetInformationJobObject(
    job: HANDLE,
    information_class: c_int,
    information: *anyopaque,
    information_bytes: DWORD,
) callconv(.winapi) BOOL;

//
// Reads a job object's accounting, for how many of its processes still run.
//
extern "kernel32" fn QueryInformationJobObject(
    job: HANDLE,
    information_class: c_int,
    information: *anyopaque,
    information_bytes: DWORD,
    returned_bytes: ?*DWORD,
) callconv(.winapi) BOOL;

//
// Puts a process in a job object before it runs any code.
//
extern "kernel32" fn AssignProcessToJobObject(job: HANDLE, process: HANDLE) callconv(.winapi) BOOL;

//
// Ends every process in a job object.
//
extern "kernel32" fn TerminateJobObject(job: HANDLE, exit_code: DWORD) callconv(.winapi) BOOL;

//
// Ends one process, for one start_job made and could not put in its job objects.
//
extern "kernel32" fn TerminateProcess(process: HANDLE, exit_code: DWORD) callconv(.winapi) BOOL;

//
// Lets a process started suspended run, once it is in its job objects.
//
extern "kernel32" fn ResumeThread(thread: HANDLE) callconv(.winapi) DWORD;

//
// Makes the anonymous pipe a job's stdout and stderr write to.
//
extern "kernel32" fn CreatePipe(
    read_end: *HANDLE,
    write_end: *HANDLE,
    attributes: ?*SecurityAttributes,
    size: DWORD,
) callconv(.winapi) BOOL;

//
// Stops the pipe's read end from going to the job's process.
//
extern "kernel32" fn SetHandleInformation(
    handle: HANDLE,
    mask: DWORD,
    flags: DWORD,
) callconv(.winapi) BOOL;

//
// Opens NUL, the job's stdin.
//
extern "kernel32" fn CreateFileW(
    name: windows.LPCWSTR,
    access: DWORD,
    share_mode: DWORD,
    attributes: ?*SecurityAttributes,
    disposition: DWORD,
    flags: DWORD,
    template: ?HANDLE,
) callconv(.winapi) HANDLE;

//
// Sets up the attribute list a process starts with, or reports its size.
//
extern "kernel32" fn InitializeProcThreadAttributeList(
    list: ?*anyopaque,
    attribute_count: DWORD,
    flags: DWORD,
    size: *usize,
) callconv(.winapi) BOOL;

//
// Puts the list of handles a process inherits in its attribute list.
//
extern "kernel32" fn UpdateProcThreadAttribute(
    list: *anyopaque,
    flags: DWORD,
    attribute: usize,
    value: *anyopaque,
    size: usize,
    previous_value: ?*anyopaque,
    return_size: ?*usize,
) callconv(.winapi) BOOL;

//
// Frees what InitializeProcThreadAttributeList set up.
//
extern "kernel32" fn DeleteProcThreadAttributeList(list: *anyopaque) callconv(.winapi) void;

//
// Reports how many bytes wait in a pipe without reading them, so smk never blocks on one.
//
extern "kernel32" fn PeekNamedPipe(
    pipe: HANDLE,
    buffer: ?*anyopaque,
    buffer_bytes: DWORD,
    bytes_read: ?*DWORD,
    bytes_available: ?*DWORD,
    bytes_left_this_message: ?*DWORD,
) callconv(.winapi) BOOL;

//
// Reads what waits in a job's pipe.
//
extern "kernel32" fn ReadFile(
    file: HANDLE,
    buffer: [*]u8,
    bytes_to_read: DWORD,
    bytes_read: ?*DWORD,
    overlapped: ?*anyopaque,
) callconv(.winapi) BOOL;

//
// Reports, without waiting, whether a job's main process has ended.
//
extern "kernel32" fn WaitForSingleObject(
    handle: HANDLE,
    milliseconds: DWORD,
) callconv(.winapi) DWORD;

//
// Reads the exit code of a job's main process once it has ended.
//
extern "kernel32" fn GetExitCodeProcess(process: HANDLE, exit_code: *DWORD) callconv(.winapi) BOOL;

//
// Makes a console event call smk's handler instead of ending smk.
//
extern "kernel32" fn SetConsoleCtrlHandler(
    handler: ?*const fn (DWORD) callconv(.winapi) BOOL,
    add: BOOL,
) callconv(.winapi) BOOL;

//
// Returns smk's standard output, for the console calls.
//
extern "kernel32" fn GetStdHandle(which: DWORD) callconv(.winapi) ?HANDLE;

//
// Reads the size of the console window smk's output shows in.
//
extern "kernel32" fn GetConsoleScreenBufferInfo(
    output: HANDLE,
    info: *ConsoleScreenBufferInfo,
) callconv(.winapi) BOOL;

//
// Reads how smk's console treats its output.
//
extern "kernel32" fn GetConsoleMode(handle: HANDLE, mode: *DWORD) callconv(.winapi) BOOL;

//
// Changes how smk's console treats its output, for escape codes.
//
extern "kernel32" fn SetConsoleMode(handle: HANDLE, mode: DWORD) callconv(.winapi) BOOL;

test {
    _ = @import("windows-process.test.zig");
}
