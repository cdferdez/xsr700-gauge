//! 2025 Yamaha XSR700 (CP2).
//! Every value is UNVERIFIED until Phase 1; see docs/research/data-sources.md.

const std = @import("std");
const core = @import("core");

const gear = core.signals.gear;

pub const name = "2025 Yamaha XSR700";

pub const protocol = core.serial.yamaha5;

/// Assumes one speed count is 1 km/h.
pub const scaling = protocol.Scaling{ .kmh_per_speed_count = 1.0 };

/// CP2 figures from community sources. The tire is an unloaded 180/55ZR17;
/// the loaded rolling circumference is a few percent smaller.
pub const drivetrain = gear.Drivetrain{
    .primary = 1.925,
    .gears = .{ 2.846, 2.125, 1.632, 1.300, 1.091, 0.964 },
    .final = 43.0 / 16.0,
    .tire_circumference_m = 1.979,
};

pub const gear_tolerance = 0.04;

pub const detector = gear.GearDetector.init(drivetrain, gear_tolerance, .{
    .rpm = protocol.rpm_per_count,
    .mph = core.units.kmhToMph(scaling.kmh_per_speed_count),
}) catch unreachable;

pub const tuning = core.signals.Tuning{
    .stale_after_ms = 500,
    .rpm_tau_ms = 100,
    .speed_tau_ms = 300,
    .gear_hold_ms = 1000,
};

const testing = std.testing;

test "bytes become display state through this bike's configuration" {
    var reader = core.serial.FrameReader(protocol){};
    var store = core.signals.SignalStore.init(detector, tuning);

    const frame = protocol.withChecksum(.{ 54, 48, 0, 120 });
    const garbage = [_]u8{ 0x13, 0x37 };
    const stream = garbage ++ frame ++ frame ++ frame ++ frame;

    for (stream) |byte| {
        const decoded = reader.push(byte) orelse continue;
        for (protocol.readings(decoded, scaling)) |r| store.apply(r, 0);
    }
    const s = store.state(0);

    try testing.expectEqual(@as(?u16, 2700), s.rpm);
    try testing.expectEqual(@as(?u3, 4), s.gear);
    try testing.expectEqual(@as(?i16, 194), s.coolant_f);
}
