//
// Tests test-grace-period.zig: each stage a settling job passes through, and when it moves on.
//

const std = @import("std");
const test_grace_period = @import("test-grace-period.zig");

const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const lane_scheduler = @import("lane-scheduler.zig");

const exited_ok: lane_scheduler.ExitStatus = .{ .exited = 0 };
const by_itself: lane_scheduler.SettleStart = .{
    .is_ended_by_itself = true,
    .kill_ms = null,
};
const killed: lane_scheduler.SettleStart = .{
    .is_ended_by_itself = false,
    .kill_ms = null,
};
const grace_ms = test_grace_period.leftover_grace_ms;

//
// A job that ended by itself gives its leftovers the grace period. A stopped one keeps what is
// left of the grace period SIGTERM began, and one already sent SIGKILL has none.
//
test "begin sets the grace deadline" {
    const ended = test_grace_period.begin(exited_ok, by_itself, true, 0, 1000);
    try expectEqual(test_grace_period.Stage.grace, ended.stage);
    try expectEqual(@as(i64, 1000 + grace_ms), ended.deadline_ms);

    const terminated: lane_scheduler.SettleStart = .{
        .is_ended_by_itself = false,
        .kill_ms = 9000,
    };
    const stopped = test_grace_period.begin(exited_ok, terminated, true, 0, 1000);
    try expectEqual(test_grace_period.Stage.grace, stopped.stage);
    try expectEqual(@as(i64, 9000), stopped.deadline_ms);

    const already_killed = test_grace_period.begin(exited_ok, killed, true, 0, 1000);
    try expectEqual(@as(i64, 1000), already_killed.deadline_ms);
}

//
// A job allowed to leave processes running goes straight to copying its output.
//
test "begin skips the leftover check when it is not wanted" {
    const settling = test_grace_period.begin(exited_ok, by_itself, false, 7, 1000);
    try expectEqual(test_grace_period.Stage.draining, settling.stage);
    try expectEqual(@as(u64, 7), settling.read_count);
    try expectEqual(@as(i64, 1000), settling.drain_started_ms);
}

//
// Leftovers that end within the grace period are not counted.
//
test "leftovers that end in time are not counted" {
    var settling = test_grace_period.begin(exited_ok, by_itself, true, 0, 1000);
    const early = test_grace_period.check_leftovers(&settling, true, 0, 1200);
    try expectEqual(test_grace_period.Action.none, early);
    try expectEqual(test_grace_period.Stage.grace, settling.stage);
    const ended = test_grace_period.check_leftovers(&settling, false, 3, 1300);
    try expectEqual(test_grace_period.Action.none, ended);
    try expectEqual(test_grace_period.Stage.draining, settling.stage);
    try expect(!settling.has_leftover);
    try expectEqual(@as(u64, 3), settling.read_count);
}

//
// Leftovers still alive after the grace period are killed and counted, and a kill that works is
// not an unkillable process.
//
test "leftovers alive after the grace period are killed" {
    var settling = test_grace_period.begin(exited_ok, by_itself, true, 0, 1000);
    const action = test_grace_period.check_leftovers(&settling, true, 0, 1000 + grace_ms);
    try expectEqual(test_grace_period.Action.kill, action);
    try expectEqual(test_grace_period.Stage.confirming, settling.stage);
    try expect(settling.has_leftover);

    _ = test_grace_period.check_leftovers(&settling, false, 0, 1600);
    try expectEqual(test_grace_period.Stage.draining, settling.stage);
    try expect(!settling.is_unkillable);
}

//
// A leftover that survives the kill for the grace period is one smk could not kill.
//
test "a leftover that survives the kill is unkillable" {
    var settling = test_grace_period.begin(exited_ok, by_itself, true, 0, 1000);
    _ = test_grace_period.check_leftovers(&settling, true, 0, 1000 + grace_ms);
    _ = test_grace_period.check_leftovers(&settling, true, 0, 1600);
    try expectEqual(test_grace_period.Stage.confirming, settling.stage);
    _ = test_grace_period.check_leftovers(&settling, true, 0, 1000 + 2 * grace_ms);
    try expectEqual(test_grace_period.Stage.draining, settling.stage);
    try expect(settling.is_unkillable);
}

//
// A stopped job's leftovers are killed when its grace period ends, but not counted against it.
// One that survives the kill is still recorded as unkillable.
//
test "a stopped job's leftovers are killed but not counted" {
    var stopped = test_grace_period.begin(exited_ok, killed, true, 0, 1000);
    const action = test_grace_period.check_leftovers(&stopped, true, 0, 1000);
    try expectEqual(test_grace_period.Action.kill, action);
    try expect(!stopped.has_leftover);
    _ = test_grace_period.check_leftovers(&stopped, true, 0, 1000 + grace_ms);
    try expect(stopped.is_unkillable);
    try expect(!stopped.has_leftover);
}

//
// Copying ends when the output ends, when it has been quiet long enough, or at the time limit,
// which alone cuts it short.
//
test "check_output ends the copy" {
    var ended = test_grace_period.begin(exited_ok, by_itself, false, 0, 1000);
    test_grace_period.check_output(&ended, 2, true, 1010);
    try expectEqual(test_grace_period.Stage.done, ended.stage);
    try expect(!ended.is_output_cut_short);

    var quiet = test_grace_period.begin(exited_ok, by_itself, false, 0, 1000);
    test_grace_period.check_output(&quiet, 1, false, 1100);
    try expectEqual(test_grace_period.Stage.draining, quiet.stage);
    try expectEqual(@as(i64, 1100), quiet.last_output_ms);
    test_grace_period.check_output(&quiet, 1, false, 1100 + test_grace_period.drain_quiet_ms);
    try expectEqual(test_grace_period.Stage.done, quiet.stage);
    try expect(!quiet.is_output_cut_short);

    var chatty = test_grace_period.begin(exited_ok, by_itself, false, 0, 1000);
    var reads: u64 = 0;
    var now_ms: i64 = 1000;
    while (chatty.stage == .draining) {
        reads += 1;
        now_ms += 100;
        test_grace_period.check_output(&chatty, reads, false, now_ms);
    }
    try expect(chatty.is_output_cut_short);
    try expectEqual(@as(i64, 1000 + test_grace_period.drain_total_ms), now_ms);
}
