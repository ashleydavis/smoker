//
// Tests lane-runner.zig's pure decisions. The loop itself runs real processes, which smk's smoke
// tests cover.
//

const std = @import("std");
const lane_runner = @import("lane-runner.zig");

const expectEqual = std.testing.expectEqual;

//
// The loop waits briefly only while a job's output has ended, its main process is not yet
// reaped, and the output ended recently; otherwise it waits the usual pass.
//
test "wait_ms_for" {
    try expectEqual(@as(i32, 50), lane_runner.wait_ms_for(.running, null, 1000));
    try expectEqual(@as(i32, 1), lane_runner.wait_ms_for(.running, 990, 1000));
    try expectEqual(@as(i32, 1), lane_runner.wait_ms_for(.stopping, 990, 1000));
    try expectEqual(@as(i32, 50), lane_runner.wait_ms_for(.running, 800, 1000));
    try expectEqual(@as(i32, 50), lane_runner.wait_ms_for(.settling, 990, 1000));
}
