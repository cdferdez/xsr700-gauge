const std = @import("std");
const core = @import("core");
const bike = @import("bike");

pub fn main(init: std.process.Init) !void {
    _ = init;

    var reader = core.serial.FrameReader(bike.protocol){};
    var store = core.signals.SignalStore{ .detector = bike.detector, .stale_after_ms = bike.stale_after_ms };

    const frame = bike.protocol.withChecksum(.{ 54, 48, 0, 120 });
    for (frame ++ frame ++ frame) |byte| {
        const decoded = reader.push(byte) orelse continue;
        for (bike.protocol.readings(decoded, bike.scaling)) |r| store.apply(r, 0);
    }

    const s = store.state(0);
    std.debug.print("XSR700 gauge (core v{s}, bike: {s})\n", .{ core.version, bike.name });
    std.debug.print("rpm={?d} mph={?d:.1} gear={?d} coolant={?d}F\n", .{ s.rpm, s.speed_mph, s.gear, s.coolant_f });
}

test "core is importable" {
    try std.testing.expectEqualStrings("0.1.0", core.version);
}
