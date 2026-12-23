const std = @import("std");
const core = @import("core");
const Sample = @import("../sources.zig").Sample;

/// Plays back a ride log CSV in the format tools/make_ride.py writes.
/// Columns can come in any order; `gear` and `true_gear` are optional.
pub const Replay = struct {
    lines: std.mem.SplitIterator(u8, .scalar),
    columns: Columns,
    width: usize,
    /// The line last read, for error messages.
    line: usize = 1,
    buffer: [required_readings + 1]core.Reading = undefined,

    pub const Error = error{ MissingColumn, WrongFieldCount, BadValue };

    const Columns = struct {
        t_ms: usize,
        rpm: usize,
        speed_kmh: usize,
        coolant_c: usize,
        fuel_pct: usize,
        neutral: usize,
        gear: ?usize,
        true_gear: ?usize,
    };

    const max_width = 16;
    const required_readings = 5;

    pub fn init(csv: []const u8) Error!Replay {
        var lines = std.mem.splitScalar(u8, csv, '\n');
        const header = trimCr(lines.next().?);
        const width = std.mem.count(u8, header, ",") + 1;
        if (width > max_width) return error.WrongFieldCount;
        return .{ .lines = lines, .columns = try findColumns(header), .width = width };
    }

    pub fn next(self: *Replay) Error!?Sample {
        const row = while (self.lines.next()) |raw| {
            self.line += 1;
            const line = trimCr(raw);
            if (line.len > 0) break line;
        } else return null;

        var fields: [max_width][]const u8 = undefined;
        var count: usize = 0;
        var it = std.mem.splitScalar(u8, row, ',');
        while (it.next()) |field| : (count += 1) {
            if (count == self.width) return error.WrongFieldCount;
            fields[count] = field;
        }
        if (count != self.width) return error.WrongFieldCount;

        const c = self.columns;
        self.buffer[0..required_readings].* = .{
            .{ .rpm = try parse(u16, fields[c.rpm]) },
            .{ .speed_kmh = try parse(f32, fields[c.speed_kmh]) },
            .{ .coolant_c = try parse(i16, fields[c.coolant_c]) },
            .{ .fuel_pct = try parse(u8, fields[c.fuel_pct]) },
            .{ .neutral = try parse(bool, fields[c.neutral]) },
        };
        var len: usize = required_readings;
        if (c.gear) |i| {
            self.buffer[len] = .{ .gear = try parseSensorGear(fields[i]) };
            len += 1;
        }

        return .{
            .at_ms = try parse(u32, fields[c.t_ms]),
            .readings = self.buffer[0..len],
            .true_gear = if (c.true_gear) |i| try parse(u3, fields[i]) else null,
        };
    }

    fn findColumns(header: []const u8) Error!Columns {
        var columns: Columns = undefined;
        inline for (comptime std.meta.fieldNames(Columns)) |name| {
            const index = columnIndex(header, name);
            @field(columns, name) = if (@FieldType(Columns, name) == usize) index orelse return error.MissingColumn else index;
        }
        return columns;
    }

    fn columnIndex(header: []const u8, name: []const u8) ?usize {
        var it = std.mem.splitScalar(u8, header, ',');
        var i: usize = 0;
        while (it.next()) |column| : (i += 1) {
            if (std.mem.eql(u8, column, name)) return i;
        }
        return null;
    }
};

fn trimCr(line: []const u8) []const u8 {
    return std.mem.trimEnd(u8, line, "\r");
}

fn parse(comptime T: type, text: []const u8) Replay.Error!T {
    return switch (@typeInfo(T)) {
        .int => std.fmt.parseInt(T, text, 10),
        .float => std.fmt.parseFloat(T, text),
        .bool => if (std.mem.eql(u8, text, "1")) true else if (std.mem.eql(u8, text, "0")) false else error.BadValue,
        else => @compileError("no CSV parser for " ++ @typeName(T)),
    } catch error.BadValue;
}

/// Blank means the sensor reports no gear engaged.
fn parseSensorGear(text: []const u8) Replay.Error!?u3 {
    if (text.len == 0) return null;
    const gear = try parse(u3, text);
    return if (gear == 0) error.BadValue else gear;
}

const testing = std.testing;

const ride =
    \\t_ms,rpm,speed_kmh,coolant_c,fuel_pct,neutral,true_gear
    \\0,1300,0,62,71,1,0
    \\50,3150,21.5,63,71,0,1
    \\
;

test "each row becomes one timed sample" {
    var replay = try Replay.init(ride);

    const idle = (try replay.next()).?;
    try testing.expectEqual(0, idle.at_ms);
    try testing.expectEqual(0, idle.true_gear);
    try testing.expectEqualSlices(core.Reading, &.{
        .{ .rpm = 1300 },
        .{ .speed_kmh = 0 },
        .{ .coolant_c = 62 },
        .{ .fuel_pct = 71 },
        .{ .neutral = true },
    }, idle.readings);

    const moving = (try replay.next()).?;
    try testing.expectEqual(50, moving.at_ms);
    try testing.expectEqual(1, moving.true_gear);
    try testing.expectEqual(core.Reading{ .speed_kmh = 21.5 }, moving.readings[1]);

    try testing.expectEqual(null, try replay.next());
}

test "columns can come in any order and the optional ones can be missing" {
    var replay = try Replay.init("neutral,fuel_pct,coolant_c,speed_kmh,rpm,t_ms\r\n0,50,90,48,2400,7\r\n");
    const sample = (try replay.next()).?;
    try testing.expectEqual(7, sample.at_ms);
    try testing.expectEqual(null, sample.true_gear);
    try testing.expectEqual(core.Reading{ .rpm = 2400 }, sample.readings[0]);
    try testing.expectEqual(5, sample.readings.len);
}

test "a gear column feeds the sensor gear, blank meaning none engaged" {
    var replay = try Replay.init(
        \\t_ms,rpm,speed_kmh,coolant_c,fuel_pct,neutral,gear
        \\0,1300,0,62,71,1,
        \\50,3150,21.5,63,71,0,1
    );
    try testing.expectEqual(core.Reading{ .gear = null }, (try replay.next()).?.readings[5]);
    try testing.expectEqual(core.Reading{ .gear = 1 }, (try replay.next()).?.readings[5]);
}

test "a missing required column is rejected" {
    try testing.expectError(error.MissingColumn, Replay.init("t_ms,rpm,speed_kmh,coolant_c,neutral\n"));
}

test "a bad row reports its line" {
    var replay = try Replay.init(ride ++ "100,fast,0,62,71,0,1\n");
    _ = try replay.next();
    _ = try replay.next();
    try testing.expectError(error.BadValue, replay.next());
    try testing.expectEqual(4, replay.line);
}

test "a row with the wrong number of fields is rejected" {
    var replay = try Replay.init(ride ++ "100,3000,30\n");
    _ = try replay.next();
    _ = try replay.next();
    try testing.expectError(error.WrongFieldCount, replay.next());
}
