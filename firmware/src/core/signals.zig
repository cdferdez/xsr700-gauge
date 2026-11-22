const signal_store = @import("signals/signal_store.zig");

pub const SignalStore = signal_store.SignalStore;
pub const gear = @import("signals/gear.zig");

test {
    _ = signal_store;
    _ = gear;
}
