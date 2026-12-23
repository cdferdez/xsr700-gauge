const std = @import("std");
const core = @import("core");
const bike = @import("bike");
const sources = @import("sources.zig");
const dashboard = @import("dashboard.zig");
const window = @import("window.zig");

const frame_ms = 100;
const max_csv_bytes = 64 * 1024 * 1024;

const usage =
    \\usage: gauge-sim [--display=window|text] [--source=sweep | --source=replay:<file.csv>] [--speed=<factor>]
    \\
;

const Options = struct {
    display: enum { window, text } = .window,
    source: union(enum) { sweep, replay: []const u8 } = .sweep,
    speed: f32 = 1,
};

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const options = parseArgs(init.minimal.args) orelse {
        std.debug.print(usage, .{});
        std.process.exit(2);
    };
    if (options.display == .window) return window.run(io);

    var source: sources.Source = switch (options.source) {
        .sweep => .{ .sweep = .init(bike.drivetrain) },
        .replay => |path| replay: {
            const csv = std.Io.Dir.cwd().readFileAlloc(io, path, init.arena.allocator(), .limited(max_csv_bytes)) catch |err|
                std.process.fatal("{s}: {s}", .{ path, @errorName(err) });
            const replay = sources.Replay.init(csv) catch |err|
                std.process.fatal("{s}:1: {s}", .{ path, @errorName(err) });
            break :replay .{ .replay = replay };
        },
    };

    var out_buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(io, &out_buffer);
    const out = &stdout.interface;
    const live = try std.Io.File.stdout().isTty(io);

    try out.print("gauge-sim (core v{s}, bike: {s}, source: {t})\n", .{ core.version, bike.name, source });

    var store = core.signals.SignalStore.init(bike.detector, bike.tuning);
    var pacer = Pacer{ .io = io, .speed = options.speed };
    var score = GearScore{};
    var true_gear: ?u3 = null;
    var next_frame_ms: ?u32 = null;

    while (true) {
        const next = source.next() catch |err|
            std.process.fatal("{s}:{d}: {s}", .{ options.source.replay, source.replay.line, @errorName(err) });
        const sample = next orelse break;

        var frame = next_frame_ms orelse sample.at_ms;
        while (frame <= sample.at_ms) : (frame += frame_ms) {
            try pacer.waitUntil(frame);
            if (live) try out.writeAll("\r\x1b[K");
            try dashboard.write(out, store.state(frame), frame, true_gear);
            if (!live) try out.writeByte('\n');
            try out.flush();
        }
        next_frame_ms = frame;

        for (sample.readings) |reading| store.apply(reading, sample.at_ms);
        true_gear = sample.true_gear;
        if (sample.true_gear) |truth| score.add(store.state(sample.at_ms).gear, truth);
    }

    if (live) try out.writeByte('\n');
    if (score.total() > 0) {
        try out.print("gear shown vs true gear: {d} right, {d} blank, {d} wrong\n", .{ score.right, score.blank, score.wrong });
    }
    try out.flush();
}

fn parseArgs(args: std.process.Args) ?Options {
    var options = Options{};
    var it = args.iterate();
    _ = it.skip();
    while (it.next()) |arg| {
        if (std.mem.cutPrefix(u8, arg, "--display=")) |value| {
            options.display = std.meta.stringToEnum(@FieldType(Options, "display"), value) orelse return null;
        } else if (std.mem.cutPrefix(u8, arg, "--source=")) |value| {
            if (std.mem.eql(u8, value, "sweep")) {
                options.source = .sweep;
            } else if (std.mem.cutPrefix(u8, value, "replay:")) |path| {
                if (path.len == 0) return null;
                options.source = .{ .replay = path };
            } else return null;
        } else if (std.mem.cutPrefix(u8, arg, "--speed=")) |value| {
            options.speed = std.fmt.parseFloat(f32, value) catch return null;
            if (!(options.speed > 0)) return null;
        } else return null;
    }
    return options;
}

/// Maps source time onto the wall clock, starting from the first time asked for.
const Pacer = struct {
    io: std.Io,
    speed: f32,
    start: ?struct { wall: std.Io.Clock.Timestamp, source_ms: u32 } = null,

    fn waitUntil(self: *Pacer, source_ms: u32) !void {
        const start = self.start orelse {
            self.start = .{ .wall = .now(self.io, .awake), .source_ms = source_ms };
            return;
        };
        const elapsed_ms: f64 = @floatFromInt(source_ms - start.source_ms);
        const wall_ns: i96 = @intFromFloat(elapsed_ms * std.time.ns_per_ms / self.speed);
        try start.wall.addDuration(.{ .raw = .fromNanoseconds(wall_ns), .clock = .awake }).wait(self.io);
    }
};

/// How often the shown gear agreed with the gear the bike was really in.
const GearScore = struct {
    right: u32 = 0,
    blank: u32 = 0,
    wrong: u32 = 0,

    fn add(self: *GearScore, shown: ?u3, truth: u3) void {
        const expected: ?u3 = if (truth == 0) null else truth;
        if (shown == expected) {
            self.right += 1;
        } else if (shown == null) {
            self.blank += 1;
        } else {
            self.wrong += 1;
        }
    }

    fn total(self: GearScore) u32 {
        return self.right + self.blank + self.wrong;
    }
};

test {
    _ = sources;
    _ = dashboard;
}

test "a blank gear in neutral counts as right" {
    var score = GearScore{};
    score.add(null, 0);
    score.add(3, 3);
    score.add(null, 3);
    score.add(2, 1);
    score.add(1, 0);
    try std.testing.expectEqual(GearScore{ .right = 2, .blank = 1, .wrong = 2 }, score);
}
