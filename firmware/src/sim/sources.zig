//! Where Readings come from, chosen at runtime with --source.

const core = @import("core");

pub const Sweep = @import("sources/sweep.zig").Sweep;
pub const Replay = @import("sources/replay.zig").Replay;

/// Readings that arrived together, stamped with the source's clock.
pub const Sample = struct {
    at_ms: u32,
    readings: []const core.Reading,
    /// The gear the bike was really in, when the source knows it. 0 = neutral.
    true_gear: ?u3 = null,
};

pub const Source = union(enum) {
    sweep: Sweep,
    replay: Replay,

    /// null when the source has run out. The readings stay valid until the next call.
    pub fn next(self: *Source) Replay.Error!?Sample {
        return switch (self.*) {
            .sweep => |*sweep| sweep.next(),
            .replay => |*replay| replay.next(),
        };
    }
};

test {
    _ = Sweep;
    _ = Replay;
}
