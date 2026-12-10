//
// Tests guarded-output.zig: writes reach the file while it takes them, and the first failure is
// recorded, stops the run and drops later writes.
//

const std = @import("std");
const guarded_output = @import("guarded-output.zig");
const interrupt = @import("../run/interrupt.zig");

const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;
const io = std.testing.io;

//
// Writes, splats and several pieces at once included, reach a writable file unchanged.
//
test "writes pass through" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const file = try tmp.dir.createFile(io, "out.txt", .{});
    var file_writer = file.writer(io, &.{});
    var guarded = guarded_output.GuardedOutput.init(&file_writer);
    try guarded.interface.print("line {d}\n", .{1});
    try guarded.interface.splatBytesAll("ab", 3);
    var pieces = [_][]const u8{ "-x", "y" };
    try guarded.interface.writeVecAll(&pieces);
    file.close(io);

    var buffer: [64]u8 = undefined;
    const written = try tmp.dir.readFile(io, "out.txt", &buffer);
    try expectEqualStrings("line 1\nababab-xy", written);
    try expectEqual(@as(?anyerror, null), guarded.lost_error);
}

//
// A file that refuses writes gives its error once, stops the run, and later writes are dropped.
//
test "the first failure is recorded and stops the run" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    (try tmp.dir.createFile(io, "read-only.txt", .{})).close(io);
    const file = try tmp.dir.openFile(io, "read-only.txt", .{});
    defer file.close(io);
    var file_writer = file.writer(io, &.{});
    var guarded = guarded_output.GuardedOutput.init(&file_writer);

    try guarded.interface.writeAll("lost");
    try expect(guarded.lost_error != null);
    try expect(interrupt.is_interrupt_requested());
    const first_error = guarded.lost_error;
    try guarded.interface.writeAll("dropped");
    try expectEqual(first_error, guarded.lost_error);
}

//
// A write that fails after an interrupt stopped the run is the interrupt's doing, so it is not the
// error that stopped the run; one that fails first is.
//
test "stopping_error tells which came first" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    (try tmp.dir.createFile(io, "read-only.txt", .{})).close(io);
    const file = try tmp.dir.openFile(io, "read-only.txt", .{});
    defer file.close(io);
    var file_writer = file.writer(io, &.{});

    var first = guarded_output.GuardedOutput.init(&file_writer);
    try expectEqual(@as(?anyerror, null), first.stopping_error());
    first.lost_error = error.BrokenPipe;
    try expectEqual(@as(?anyerror, error.BrokenPipe), first.stopping_error());

    interrupt.request_interrupt();
    var after_interrupt = guarded_output.GuardedOutput.init(&file_writer);
    try after_interrupt.interface.writeAll("lost");
    try expect(after_interrupt.lost_error != null);
    try expect(after_interrupt.is_interrupted_first);
    try expectEqual(@as(?anyerror, null), after_interrupt.stopping_error());
}
