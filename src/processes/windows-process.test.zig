//
// Tests windows-process.zig: the command line on every platform, and the job objects and pipes on
// Windows, where they exist.
//

const std = @import("std");
const windows_process = @import("windows-process.zig");

const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualSlices = std.testing.expectEqualSlices;

//
// Each path goes in double quotes, so a path with spaces, such as one under Program Files, stays
// one argument.
//
test "command_line_of" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const command_line = try windows_process.command_line_of(
        arena,
        "C:\\Program Files\\Git\\usr\\bin\\bash.exe",
        "C:\\suite\\version\\test.sh",
    );
    const expected = std.unicode.utf8ToUtf16LeStringLiteral(
        "\"C:\\Program Files\\Git\\usr\\bin\\bash.exe\" \"C:\\suite\\version\\test.sh\"",
    );
    try expectEqualSlices(u16, expected, command_line);
    try expectEqual(0, command_line[command_line.len]);
}

//
// A new run's job object holds no process, so ending its processes ends none.
//
test "create_run_job and terminate_job" {
    const run_job = try windows_process.create_run_job();
    if (!windows_process.is_windows) {
        return error.SkipZigTest;
    }
    defer windows_process.close(run_job);
    try expectEqual(0, try windows_process.active_process_count(run_job));
    try expect(!try windows_process.terminate_job(run_job));
}
