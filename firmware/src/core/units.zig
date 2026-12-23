const std = @import("std");

pub fn celsiusToF(c: f32) f32 {
    return c * 9.0 / 5.0 + 32.0;
}

pub const mph_per_kmh = 0.621371;
pub const meters_per_mile = 1609.344;

pub fn kmhToMph(kmh: f32) f32 {
    return kmh * mph_per_kmh;
}

pub fn mphToKmh(mph: f32) f32 {
    return mph / mph_per_kmh;
}

pub fn coolantCtoF(c: i16) i16 {
    const f = celsiusToF(@floatFromInt(c));
    return @intFromFloat(@round(f));
}

const expectEqual = std.testing.expectEqual;
const expectApprox = std.testing.expectApproxEqAbs;

test "celsiusToF" {
    try expectApprox(@as(f32, 32), celsiusToF(0), 0.001);
    try expectApprox(@as(f32, 212), celsiusToF(100), 0.001);
    try expectApprox(@as(f32, -40), celsiusToF(-40), 0.001);
}

test "kmhToMph" {
    try expectApprox(@as(f32, 0), kmhToMph(0), 0.001);
    try expectApprox(@as(f32, 62.137), kmhToMph(100), 0.01);
}

test "mphToKmh undoes kmhToMph" {
    try expectApprox(@as(f32, 100), mphToKmh(62.1371), 0.001);
    try expectApprox(@as(f32, 48), mphToKmh(kmhToMph(48)), 0.001);
}

test "coolantCtoF rounds to whole degrees" {
    try expectEqual(@as(i16, 198), coolantCtoF(92));
    try expectEqual(@as(i16, -4), coolantCtoF(-20));
}
