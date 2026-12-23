const std = @import("std");
const core = @import("core");
const Sample = @import("../sources.zig").Sample;

/// A repeating test pattern that needs no file: idle in neutral, then a pull
/// through every gear with speed always matching rpm for that gear.
pub const Sweep = struct {
    drivetrain: core.signals.gear.Drivetrain,
    now_ms: u32 = 0,
    buffer: [5]core.Reading = undefined,

    const step_ms = 50;
    const idle_ms = 2000;
    const pull_ms = 2500;
    const idle_rpm = 1300;
    const launch_rpm = 3000;
    const shift_rpm = 9000;
    const coolant_min_c = 70;
    const coolant_range_c = 40;
    const coolant_ms_per_c = 2000;
    const full_pct = 100;
    const fuel_ms_per_pct = 1000;

    pub fn init(drivetrain: core.signals.gear.Drivetrain) Sweep {
        return .{ .drivetrain = drivetrain };
    }

    pub fn cycleMs(self: Sweep) u32 {
        const gear_count: u32 = @intCast(self.drivetrain.gears.len);
        return idle_ms + gear_count * pull_ms;
    }

    pub fn next(self: *Sweep) ?Sample {
        const t = self.now_ms;
        self.now_ms +%= step_ms;

        var gear: u3 = 0;
        var rpm: f32 = idle_rpm;
        var kmh: f32 = 0;

        const in_cycle = t % self.cycleMs();
        if (in_cycle >= idle_ms) {
            const pulling = in_cycle - idle_ms;
            const index = pulling / pull_ms;
            const progress = @as(f32, @floatFromInt(pulling % pull_ms)) / pull_ms;
            const gears = self.drivetrain.gears;
            const start_rpm = if (index == 0) launch_rpm else shift_rpm * gears[index] / gears[index - 1];

            gear = @intCast(index + 1);
            rpm = start_rpm + (shift_rpm - start_rpm) * progress;
            kmh = core.units.mphToKmh(rpm / self.drivetrain.rpmPerMph(index));
        }

        self.buffer = .{
            .{ .rpm = @intFromFloat(rpm) },
            .{ .speed_kmh = kmh },
            .{ .coolant_c = @intCast(coolant_min_c + t / coolant_ms_per_c % coolant_range_c) },
            .{ .fuel_pct = @intCast(full_pct - t / fuel_ms_per_pct % (full_pct + 1)) },
            .{ .neutral = gear == 0 },
        };
        return .{ .at_ms = t, .readings = &self.buffer, .true_gear = gear };
    }
};

const bike = @import("bike");

test "the sweep visits every gear and its speed always matches the gear" {
    var sweep = Sweep.init(bike.drivetrain);
    var seen: std.StaticBitSet(8) = .empty;

    while (sweep.now_ms < sweep.cycleMs()) {
        const sample = sweep.next().?;
        const rpm = sample.readings[0].rpm;
        const mph = core.units.kmhToMph(sample.readings[1].speed_kmh);
        const truth = sample.true_gear.?;

        const expected: ?u3 = if (truth == 0) null else truth;
        try std.testing.expectEqual(expected, bike.detector.gear(rpm, mph));
        seen.set(truth);
    }
    try std.testing.expectEqual(bike.drivetrain.gears.len + 1, seen.count());
}

test "the sweep repeats" {
    var sweep = Sweep.init(bike.drivetrain);
    const first = sweep.next().?.readings[0].rpm;
    sweep.now_ms = sweep.cycleMs();
    try std.testing.expectEqual(first, sweep.next().?.readings[0].rpm);
}
