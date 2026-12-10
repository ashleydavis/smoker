//
// Tests supervisor.zig: the exit code the run's process ends with and the errno of a failed call.
// The fork itself runs in every smoke test.
//

const std = @import("std");
const supervisor = @import("supervisor.zig");

const expectEqual = std.testing.expectEqual;

//
// An exit gives its code, and a signal gives 128 plus its number.
//
test "exit_code_of" {
    try expectEqual(@as(u8, 0), supervisor.exit_code_of(0));
    try expectEqual(@as(u8, 3), supervisor.exit_code_of(3 << 8));
    try expectEqual(@as(u8, 128 + 9), supervisor.exit_code_of(9));
    try expectEqual(@as(u8, 128 + 15), supervisor.exit_code_of(15));
}

//
// Zero or more is success; a negative result gives the call's errno.
//
test "result_errno" {
    try expectEqual(std.posix.E.SUCCESS, supervisor.result_errno(0));
    try expectEqual(std.posix.E.SUCCESS, supervisor.result_errno(42));
    _ = std.c.close(-1);
    try expectEqual(std.posix.E.BADF, supervisor.result_errno(-1));
}

//
// A pid ends the wait, EINTR waits again, and any other failure is an error.
//
test "is_wait_done" {
    try std.testing.expect(try supervisor.is_wait_done(42));
    const interrupted_errno = @intFromEnum(std.posix.E.INTR);
    std.c._errno().* = interrupted_errno;
    try std.testing.expect(!try supervisor.is_wait_done(-1));
    std.c._errno().* = @intFromEnum(std.posix.E.CHILD);
    try std.testing.expectError(error.SystemCallFailed, supervisor.is_wait_done(-1));
}
