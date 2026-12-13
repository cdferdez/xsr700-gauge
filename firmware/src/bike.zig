//! The bike chosen with -Dbike, built from bikes/<name>/bike.zon.

const std = @import("std");
const core = @import("core");

const gear = core.signals.gear;

pub const Protocol = enum { yamaha5 };

/// The shape of bikes/<name>/bike.zon. A missing or unknown field is a compile error.
pub const Spec = struct {
    name: []const u8,
    drivetrain: struct {
        primary: f32,
        gears: []const f32,
        front_sprocket: u8,
        rear_sprocket: u8,
        tire_circumference_m: f32,
    },
    ecu: struct {
        protocol: Protocol,
        kmh_per_speed_count: f32,
    },
    gauge: struct {
        gear_tolerance: f32,
        tuning: core.signals.Tuning,
    },
};

const spec: Spec = @import("bike_spec");

pub const name = spec.name;

pub const protocol = switch (spec.ecu.protocol) {
    .yamaha5 => core.serial.yamaha5,
};

pub const scaling = protocol.Scaling{ .kmh_per_speed_count = spec.ecu.kmh_per_speed_count };

pub const drivetrain = gear.Drivetrain{
    .primary = spec.drivetrain.primary,
    .gears = spec.drivetrain.gears,
    .final = @as(f32, spec.drivetrain.rear_sprocket) / @as(f32, spec.drivetrain.front_sprocket),
    .tire_circumference_m = spec.drivetrain.tire_circumference_m,
};

pub const detector = gear.GearDetector.init(drivetrain, spec.gauge.gear_tolerance, .{
    .rpm = protocol.rpm_per_count,
    .mph = core.units.kmhToMph(scaling.kmh_per_speed_count),
}) catch |err| @compileError("bike.zon: " ++ @errorName(err));

pub const tuning = spec.gauge.tuning;

const testing = std.testing;

test "every gear of this bike is recognized at 6000 rpm" {
    for (0..drivetrain.gears.len) |i| {
        var store = core.signals.SignalStore.init(detector, tuning);
        const mph = 6000 / drivetrain.rpmPerMph(i);
        const speed_counts = @round(mph / core.units.kmhToMph(scaling.kmh_per_speed_count));

        store.apply(.{ .rpm = 6000 }, 0);
        store.apply(.{ .speed_kmh = speed_counts * scaling.kmh_per_speed_count }, 0);

        try testing.expectEqual(@as(?u3, @intCast(i + 1)), store.state(0).gear);
    }
}
