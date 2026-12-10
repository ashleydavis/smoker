//
// smk's standard output while tests run. When a write fails, for example because smk's output is
// piped into `head`, which has exited, the failure must not stop smk with tests still running and
// teardown.sh not run. So the first failure is recorded, the run is stopped as Ctrl-C stops it,
// and later writes are dropped; smk reports the failure once the run has ended.
//

const std = @import("std");
const interrupt = @import("../run/interrupt.zig");

const Io = std.Io;

//
// A writer over standard output that records its first failure instead of returning it.
//
pub const GuardedOutput = struct {
    //
    // Standard output, which every write goes to until one fails.
    //
    file_writer: *Io.File.Writer,
    //
    // The error the first failed write gave, or null while every write has worked.
    //
    lost_error: ?anyerror = null,
    //
    // Whether the run had been interrupted when the first write failed. Ctrl-C reaches every
    // process in the terminal's foreground group, so a `tee` that smk's output is piped into dies
    // with it, and the failure that follows comes from the interrupt.
    //
    is_interrupted_first: bool = false,
    //
    // The writer smk writes its output through.
    //
    interface: Io.Writer = .{
        .vtable = &.{
            .drain = drain,
        },
        .buffer = &.{},
    },

    //
    // Makes a guarded writer over `file_writer`.
    //
    pub fn init(file_writer: *Io.File.Writer) GuardedOutput {
        return .{
            .file_writer = file_writer,
        };
    }

    //
    // Returns the error that stopped the run by failing a write, or null when no write failed or
    // the first one failed after an interrupt had already stopped the run.
    //
    pub fn stopping_error(guarded: *const GuardedOutput) ?anyerror {
        if (guarded.is_interrupted_first) {
            return null;
        }
        return guarded.lost_error;
    }
};

//
// Writes `data`, with its last slice `splat` times, to standard output while no write has failed.
// A failure is recorded and stops the run, and the bytes count as written either way.
//
fn drain(writer: *Io.Writer, data: []const []const u8, splat: usize) Io.Writer.Error!usize {
    const guarded: *GuardedOutput = @alignCast(@fieldParentPtr("interface", writer));
    const count = Io.Writer.countSplat(data, splat);
    if (guarded.lost_error == null) {
        write_splat(&guarded.file_writer.interface, data, splat) catch {
            guarded.lost_error = guarded.file_writer.err orelse error.WriteFailed;
            guarded.is_interrupted_first = interrupt.is_interrupt_requested();
            interrupt.request_interrupt();
        };
    }
    return count;
}

//
// Writes every slice of `data` to `target`, the last one `splat` times.
//
fn write_splat(target: *Io.Writer, data: []const []const u8, splat: usize) Io.Writer.Error!void {
    std.debug.assert(data.len > 0);
    for (data[0 .. data.len - 1]) |slice| {
        try target.writeAll(slice);
    }
    for (0..splat) |_| {
        try target.writeAll(data[data.len - 1]);
    }
}

test {
    _ = @import("guarded-output.test.zig");
}
