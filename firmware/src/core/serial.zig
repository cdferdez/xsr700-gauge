const frame_reader = @import("serial/frame_reader.zig");

pub const protocol = @import("serial/protocol.zig");
pub const FrameReader = frame_reader.FrameReader;
pub const Stats = frame_reader.Stats;
pub const Sync = frame_reader.Sync;

pub const yamaha5 = @import("serial/yamaha5.zig");

test {
    _ = protocol;
    _ = frame_reader;
    _ = yamaha5;
    _ = @import("serial/yamaha5_vectors_test.zig");
}
