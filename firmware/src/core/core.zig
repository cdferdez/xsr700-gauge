pub const version = "0.1.0";

pub const Reading = @import("reading.zig").Reading;
pub const State = @import("state.zig").State;
pub const Lamps = @import("state.zig").Lamps;
pub const units = @import("units.zig");

pub const serial = @import("serial.zig");
pub const signals = @import("signals.zig");

test {
    _ = @import("reading.zig");
    _ = @import("state.zig");
    _ = units;
    _ = serial;
    _ = signals;
}
