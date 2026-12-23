const std = @import("std");
const lv = @import("lvgl");

pub const width = 960;
pub const height = 320;

const max_idle_ms = lv.LV_DEF_REFR_PERIOD;

const amber = 0xFFB000;

/// Opens the simulator window and keeps LVGL running until it is closed.
pub fn run(io: std.Io) !void {
    lv.lv_init();

    const display = lv.lv_sdl_window_create(width, height) orelse return error.WindowFailed;
    lv.lv_sdl_window_set_title(display, "XSR700 gauge");

    const screen = lv.lv_screen_active();
    lv.lv_obj_set_style_bg_color(screen, lv.lv_color_black(), 0);

    const label = lv.lv_label_create(screen);
    lv.lv_label_set_text(label, "XSR700");
    lv.lv_obj_set_style_text_color(label, lv.lv_color_hex(amber), 0);
    lv.lv_obj_set_style_text_font(label, &lv.lv_font_montserrat_48, 0);
    lv.lv_obj_center(label);

    while (true) {
        const idle_ms = lv.lv_timer_handler();
        try io.sleep(.fromMilliseconds(@min(idle_ms, max_idle_ms)), .awake);
    }
}
