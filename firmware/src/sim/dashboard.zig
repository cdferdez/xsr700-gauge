const std = @import("std");
const core = @import("core");

const Writer = std.Io.Writer;

const bar_cells = 20;
const bar_full_rpm = 10_000;

/// The State as one line of text, blanks shown as dashes like the real gauge will.
pub fn write(out: *Writer, state: core.State, at_ms: u32, true_gear: ?u3) Writer.Error!void {
    try out.print("{d:>6.1}s  ", .{@as(f32, @floatFromInt(at_ms)) / 1000});
    try optional(out, "gear {d}", state.gear, "gear -");
    try optional(out, "  {d:>5} rpm ", state.rpm, "   ---- rpm ");
    try writeBar(out, state.rpm orelse 0);
    try optional(out, "  {d:>5.1} mph", state.speed_mph, "   --.- mph");
    try optional(out, "  {d}F", state.coolant_f, "  ---F");
    try optional(out, "  fuel {d:>3}%", state.fuel_pct, "  fuel ---%");
    try out.writeAll(if (state.lamps.neutral) "  N" else "   ");
    try out.writeAll(if (state.lamps.engine_warning) " ENG" else "    ");
    if (true_gear) |g| {
        if (g == 0) try out.writeAll("  (true N)") else try out.print("  (true {d})", .{g});
    }
}

fn optional(out: *Writer, comptime format: []const u8, value: anytype, blank: []const u8) Writer.Error!void {
    if (value) |v| try out.print(format, .{v}) else try out.writeAll(blank);
}

fn writeBar(out: *Writer, rpm: u16) Writer.Error!void {
    const lit = @min(bar_cells, @as(u32, rpm) * bar_cells / bar_full_rpm);
    try out.writeByte('|');
    for (0..bar_cells) |i| try out.writeAll(if (i < lit) "#" else ".");
    try out.writeByte('|');
}

fn render(buffer: []u8, state: core.State, at_ms: u32, true_gear: ?u3) ![]const u8 {
    var out = Writer.fixed(buffer);
    try write(&out, state, at_ms, true_gear);
    return out.buffered();
}

test "a full state" {
    var buffer: [128]u8 = undefined;
    const state = core.State{ .rpm = 5230, .speed_mph = 48.24, .gear = 4, .coolant_f = 194, .fuel_pct = 71 };
    try std.testing.expectEqualStrings(
        "  12.3s  gear 4   5230 rpm |##########..........|   48.2 mph  194F  fuel  71%         (true 4)",
        try render(&buffer, state, 12_340, 4),
    );
}

test "no data shows dashes and lamps show when lit" {
    var buffer: [128]u8 = undefined;
    const state = core.State{ .lamps = .{ .neutral = true, .engine_warning = true } };
    try std.testing.expectEqualStrings(
        "   0.0s  gear -   ---- rpm |....................|   --.- mph  ---F  fuel ---%  N ENG",
        try render(&buffer, state, 0, null),
    );
}
