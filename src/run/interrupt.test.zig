//
// Tests interrupt.zig: a stop requested on a condition sets the interrupt flag.
//

const std = @import("std");
const interrupt = @import("interrupt.zig");

//
// A condition that holds stops the run as an interrupt does.
//
test "request_interrupt_if" {
    interrupt.request_interrupt_if(true);
    try std.testing.expect(interrupt.is_interrupt_requested());
}

//
// A signal that is ignored keeps being ignored; any other gets the wanted handler.
//
test "chosen_action" {
    const posix = std.posix;
    const ignored: posix.Sigaction = .{
        .handler = .{
            .handler = posix.SIG.IGN,
        },
        .mask = posix.sigemptyset(),
        .flags = 0,
    };
    const default: posix.Sigaction = .{
        .handler = .{
            .handler = posix.SIG.DFL,
        },
        .mask = posix.sigemptyset(),
        .flags = 0,
    };
    const wanted: posix.Sigaction = .{
        .handler = .{
            .handler = posix.SIG.IGN,
        },
        .mask = posix.sigemptyset(),
        .flags = posix.SA.RESTART,
    };
    try std.testing.expectEqual(@as(c_uint, 0), interrupt.chosen_action(&ignored, &wanted).flags);
    const replaced = interrupt.chosen_action(&default, &wanted);
    try std.testing.expectEqual(@as(c_uint, posix.SA.RESTART), replaced.flags);
}
