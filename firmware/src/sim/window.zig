const std = @import("std");
const lv = @import("lvgl");
const ui = @import("ui");

pub const width = 960;
pub const height = 320;

const max_idle_ms = lv.LV_DEF_REFR_PERIOD;

/// Opens the simulator window and keeps LVGL running until it is closed.
pub fn run(io: std.Io) !void {
    lv.lv_init();

    const display = lv.lv_sdl_window_create(width, height) orelse return error.WindowFailed;
    lv.lv_sdl_window_set_title(display, "XSR700 gauge");

    ui.redline.create(lv.lv_screen_active().?);

    while (true) {
        const idle_ms = lv.lv_timer_handler();
        try io.sleep(.fromMilliseconds(@min(idle_ms, max_idle_ms)), .awake);
    }
}
