const std = @import("std");

/// Exponential moving average whose response depends on elapsed time, not on
/// how often samples arrive. After `tau_ms` it has covered 63% of a step.
pub const Ema = struct {
    tau_ms: f32,
    value: ?f32 = null,
    at_ms: u32 = 0,

    pub fn update(self: *Ema, sample: f32, now_ms: u32) f32 {
        std.debug.assert(self.tau_ms > 0);
        const prev = self.value orelse sample;
        const dt: f32 = @floatFromInt(now_ms -% self.at_ms);
        const alpha = 1 - @exp(-dt / self.tau_ms);
        const next = prev + alpha * (sample - prev);
        self.value = next;
        self.at_ms = now_ms;
        return next;
    }
};

const testing = std.testing;

fn stepResponse(tau_ms: f32, interval_ms: u32, until_ms: u32) f32 {
    var ema = Ema{ .tau_ms = tau_ms };
    _ = ema.update(0, 0);
    var t: u32 = interval_ms;
    var out: f32 = 0;
    while (t <= until_ms) : (t += interval_ms) out = ema.update(100, t);
    return out;
}

test "the first sample passes straight through" {
    var ema = Ema{ .tau_ms = 100 };
    try testing.expectEqual(@as(f32, 2400), ema.update(2400, 0));
}

test "after one time constant a step is 63% complete" {
    try testing.expectApproxEqAbs(@as(f32, 63.21), stepResponse(100, 10, 100), 0.01);
}

test "the response does not depend on the sample rate" {
    const fast = stepResponse(100, 5, 200);
    const slow = stepResponse(100, 50, 200);
    const one_jump = stepResponse(100, 200, 200);
    try testing.expectApproxEqAbs(fast, slow, 0.001);
    try testing.expectApproxEqAbs(fast, one_jump, 0.001);
}

test "noise is damped and a step still settles within five time constants" {
    var ema = Ema{ .tau_ms = 100 };
    var t: u32 = 0;
    var lo: f32 = std.math.inf(f32);
    var hi: f32 = -std.math.inf(f32);
    while (t <= 1000) : (t += 10) {
        const noisy: f32 = if ((t / 10) % 2 == 0) 3200 else 2800;
        const out = ema.update(noisy, t);
        if (t >= 500) {
            lo = @min(lo, out);
            hi = @max(hi, out);
        }
    }
    try testing.expect(hi - lo < 400.0 / 10.0);

    const target: f32 = 5000;
    var out: f32 = 0;
    const step_at = t;
    while (t <= step_at + 500) : (t += 10) out = ema.update(target, t);
    try testing.expect(@abs(target - out) < 0.01 * target);
}

test "after a long silence the next sample is taken almost as is" {
    var ema = Ema{ .tau_ms = 100 };
    _ = ema.update(2400, 0);
    try testing.expectApproxEqAbs(@as(f32, 6000), ema.update(6000, 5000), 0.01);
}

test "elapsed time survives the millisecond clock wrapping" {
    var ema = Ema{ .tau_ms = 100 };
    _ = ema.update(0, std.math.maxInt(u32) - 49);
    try testing.expectApproxEqAbs(@as(f32, 63.21), ema.update(100, 50), 0.01);
}
