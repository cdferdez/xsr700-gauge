const std = @import("std");
const gear = @import("gear.zig");
const smoothing = @import("smoothing.zig");
const units = @import("../units.zig");
const State = @import("../state.zig").State;
const Reading = @import("../reading.zig").Reading;

fn Signal(comptime T: type) type {
    return struct {
        const Self = @This();

        value: T = undefined,
        at_ms: ?u32 = null,

        fn set(self: *Self, value: T, now_ms: u32) void {
            self.value = value;
            self.at_ms = now_ms;
        }

        fn fresh(self: Self, now_ms: u32, max_age_ms: u32) ?T {
            const at = self.at_ms orelse return null;
            if (now_ms -% at > max_age_ms) return null;
            return self.value;
        }
    };
}

/// Timing knobs for one bike and display.
pub const Tuning = struct {
    /// A signal not refreshed within this long is shown as unknown.
    stale_after_ms: u32,
    rpm_tau_ms: f32,
    speed_tau_ms: f32,
    /// How long the last calculated gear stays up while the calculation has
    /// no answer, e.g. with the clutch pulled during a shift.
    gear_hold_ms: u32,
};

/// The only place Readings become display State.
pub const SignalStore = struct {
    detector: gear.GearDetector,
    tuning: Tuning,

    rpm: Signal(u16) = .{},
    speed_kmh: Signal(f32) = .{},
    coolant_c: Signal(i16) = .{},
    engine_error: Signal(u8) = .{},
    fuel_pct: Signal(u8) = .{},
    sensor_gear: Signal(?u3) = .{},
    neutral: Signal(bool) = .{},

    calculated_gear: Signal(u3) = .{},
    rpm_shown: smoothing.Ema,
    speed_shown: smoothing.Ema,

    pub fn init(detector: gear.GearDetector, tuning: Tuning) SignalStore {
        return .{
            .detector = detector,
            .tuning = tuning,
            .rpm_shown = .{ .tau_ms = tuning.rpm_tau_ms },
            .speed_shown = .{ .tau_ms = tuning.speed_tau_ms },
        };
    }

    pub fn apply(self: *SignalStore, reading: Reading, now_ms: u32) void {
        switch (reading) {
            .rpm => |v| {
                self.rpm.set(v, now_ms);
                _ = self.rpm_shown.update(@floatFromInt(v), now_ms);
                self.calculateGear(now_ms);
            },
            .speed_kmh => |v| {
                self.speed_kmh.set(v, now_ms);
                _ = self.speed_shown.update(v, now_ms);
                self.calculateGear(now_ms);
            },
            .coolant_c => |v| self.coolant_c.set(v, now_ms),
            .engine_error => |v| self.engine_error.set(v, now_ms),
            .fuel_pct => |v| self.fuel_pct.set(v, now_ms),
            .gear => |v| self.sensor_gear.set(v, now_ms),
            .neutral => |v| self.neutral.set(v, now_ms),
        }
    }

    fn calculateGear(self: *SignalStore, now_ms: u32) void {
        const max_age = self.tuning.stale_after_ms;
        const rpm = self.rpm.fresh(now_ms, max_age) orelse return;
        const kmh = self.speed_kmh.fresh(now_ms, max_age) orelse return;
        const g = self.detector.gear(rpm, units.kmhToMph(kmh)) orelse return;
        self.calculated_gear.set(g, now_ms);
    }

    pub fn state(self: *const SignalStore, now_ms: u32) State {
        const max_age = self.tuning.stale_after_ms;
        const rpm_fresh = self.rpm.fresh(now_ms, max_age) != null;
        const speed_fresh = self.speed_kmh.fresh(now_ms, max_age) != null;
        const neutral = self.neutral.fresh(now_ms, max_age) orelse false;

        return .{
            .rpm = if (rpm_fresh) @as(u16, @intFromFloat(@round(self.rpm_shown.value.?))) else null,
            .speed_mph = if (speed_fresh) units.kmhToMph(self.speed_shown.value.?) else null,
            .coolant_f = if (self.coolant_c.fresh(now_ms, max_age)) |c| units.coolantCtoF(c) else null,
            .fuel_pct = self.fuel_pct.fresh(now_ms, max_age),
            .gear = self.pickGear(rpm_fresh and speed_fresh, neutral, now_ms),
            .lamps = .{
                .neutral = neutral,
                .engine_warning = if (self.engine_error.fresh(now_ms, max_age)) |e| e != 0 else false,
            },
        };
    }

    fn pickGear(self: *const SignalStore, moving_data: bool, neutral: bool, now_ms: u32) ?u3 {
        if (self.sensor_gear.fresh(now_ms, self.tuning.stale_after_ms)) |sensed| return sensed;
        if (neutral or !moving_data) return null;
        return self.calculated_gear.fresh(now_ms, self.tuning.gear_hold_ms);
    }
};

const testing = std.testing;

const meters_per_mile = 1609.344;

const rpm_per_mph_drivetrain = gear.Drivetrain{
    .primary = 1,
    .gears = &.{ 200, 150, 100, 80, 60, 50 },
    .final = 1,
    .tire_circumference_m = meters_per_mile / 60.0,
};

const test_detector = gear.GearDetector.init(rpm_per_mph_drivetrain, 0.04, .{ .rpm = 50, .mph = 0.621371 }) catch unreachable;

const test_tuning = Tuning{
    .stale_after_ms = 500,
    .rpm_tau_ms = 100,
    .speed_tau_ms = 300,
    .gear_hold_ms = 1000,
};

fn testStore() SignalStore {
    return SignalStore.init(test_detector, test_tuning);
}

fn applyFourthGear(f: *SignalStore, now_ms: u32) void {
    f.apply(.{ .rpm = 2400 }, now_ms);
    f.apply(.{ .speed_kmh = 48 }, now_ms);
    f.apply(.{ .coolant_c = 90 }, now_ms);
    f.apply(.{ .engine_error = 0 }, now_ms);
}

test "readings become display state" {
    var f = testStore();
    applyFourthGear(&f, 0);
    const s = f.state(0);

    try testing.expectEqual(@as(?u16, 2400), s.rpm);
    try testing.expectApproxEqAbs(@as(f32, 29.83), s.speed_mph.?, 0.01);
    try testing.expectEqual(@as(?i16, 194), s.coolant_f);
    try testing.expectEqual(@as(?u3, 4), s.gear);
    try testing.expectEqual(false, s.lamps.engine_warning);
}

test "a nonzero error code lights the engine warning" {
    var f = testStore();
    f.apply(.{ .engine_error = 0x2A }, 0);
    try testing.expect(f.state(0).lamps.engine_warning);
}

test "fuel level passes through and goes stale" {
    var f = testStore();
    f.apply(.{ .fuel_pct = 71 }, 0);
    try testing.expectEqual(@as(?u8, 71), f.state(500).fuel_pct);
    try testing.expectEqual(@as(?u8, null), f.state(501).fuel_pct);
}

test "a sensor gear overrides the calculated gear" {
    var f = testStore();
    applyFourthGear(&f, 0);
    f.apply(.{ .gear = 2 }, 0);
    try testing.expectEqual(@as(?u3, 2), f.state(0).gear);
}

test "a sensor reporting no gear also overrides the calculation" {
    var f = testStore();
    applyFourthGear(&f, 0);
    f.apply(.{ .gear = null }, 0);
    try testing.expectEqual(@as(?u3, null), f.state(0).gear);
}

test "the neutral switch blanks the gear and lights the lamp" {
    var f = testStore();
    applyFourthGear(&f, 0);
    f.apply(.{ .neutral = true }, 0);
    const s = f.state(0);
    try testing.expectEqual(@as(?u3, null), s.gear);
    try testing.expect(s.lamps.neutral);
}

test "signals go stale" {
    var f = testStore();
    applyFourthGear(&f, 0);
    try testing.expectEqual(@as(?u16, 2400), f.state(500).rpm);

    const s = f.state(501);
    try testing.expectEqual(@as(?u16, null), s.rpm);
    try testing.expectEqual(@as(?f32, null), s.speed_mph);
    try testing.expectEqual(@as(?u3, null), s.gear);
}

test "a stale sensor gear falls back to the calculation" {
    var f = testStore();
    f.apply(.{ .gear = 2 }, 0);
    applyFourthGear(&f, 600);
    try testing.expectEqual(@as(?u3, 4), f.state(600).gear);
}

test "staleness survives the millisecond clock wrapping" {
    var f = testStore();
    const before_wrap = std.math.maxInt(u32) - 100;
    applyFourthGear(&f, before_wrap);
    try testing.expectEqual(@as(?u16, 2400), f.state(200).rpm);
    try testing.expectEqual(@as(?u16, null), f.state(500).rpm);
}

test "the shown rpm is smoothed while the gear uses raw readings" {
    var f = testStore();
    applyFourthGear(&f, 0);
    f.apply(.{ .rpm = 3000 }, 20);
    f.apply(.{ .speed_kmh = 48 }, 20);
    const s = f.state(20);

    try testing.expect(s.rpm.? > 2400 and s.rpm.? < 2600);
    try testing.expectEqual(@as(?u3, 3), s.gear);
}

test "the shown rpm reaches a new steady value" {
    var f = testStore();
    applyFourthGear(&f, 0);
    var t: u32 = 10;
    while (t <= 500) : (t += 10) f.apply(.{ .rpm = 3000 }, t);
    try testing.expectEqual(@as(?u16, 2996), f.state(500).rpm);
}

test "the gear holds through a shift" {
    var f = testStore();
    applyFourthGear(&f, 0);
    f.apply(.{ .rpm = 2000 }, 300);
    f.apply(.{ .speed_kmh = 48 }, 300);
    try testing.expectEqual(@as(?u3, 4), f.state(300).gear);

    f.apply(.{ .rpm = 2000 }, 1001);
    f.apply(.{ .speed_kmh = 48 }, 1001);
    try testing.expectEqual(@as(?u3, null), f.state(1001).gear);
}

test "the neutral switch is not held" {
    var f = testStore();
    applyFourthGear(&f, 0);
    f.apply(.{ .neutral = true }, 100);
    try testing.expectEqual(@as(?u3, null), f.state(100).gear);
}
