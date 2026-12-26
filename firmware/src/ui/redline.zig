const lv = @import("lvgl");
const theme = @import("theme.zig");

const Obj = lv.lv_obj_t;

const main_part = lv.LV_PART_MAIN | lv.LV_STATE_DEFAULT;

const padding = 20;
const row_gap = 6;
const tach_height = 100;
const scale_height = 18;

const side_width = 220;

const meter_row_gap = 14;
const meter_bottom = 14;
const meter_column_gap = 12;
const meter_label_width = 52;
const meter_label_tracking = 1;
const segment_width = 14;
const segment_height = 12;
const segment_gap = 4;

const speed_gap = 10;
const unit_tracking = 2;

const cluster_gap = 22;
const clock_row_gap = 6;
const clock_bottom = 12;
const gear_width = 84;
const gear_height = 104;
const gear_border = 2;
const gear_radius = 8;
const gear_tracking = 2;

const temp_segments = @as([5]u32, @splat(theme.color.amber)) ++ @as([2]u32, @splat(theme.color.amber_off)) ++ [_]u32{theme.color.red_off};
const fuel_segments = @as([6]u32, @splat(theme.color.amber)) ++ @as([2]u32, @splat(theme.color.amber_off));

pub fn create(screen: *Obj) void {
    lv.lv_obj_set_style_bg_color(screen, lv.lv_color_hex(theme.color.background), main_part);

    const root = box(screen);
    lv.lv_obj_set_size(root, lv.lv_pct(100), lv.lv_pct(100));
    lv.lv_obj_set_style_pad_all(root, padding, main_part);
    lv.lv_obj_set_style_pad_row(root, row_gap, main_part);
    lv.lv_obj_set_flex_flow(root, lv.LV_FLEX_FLOW_COLUMN);

    const tach = box(root);
    lv.lv_obj_set_size(tach, lv.lv_pct(100), tach_height);

    scale(root);

    const readouts = box(root);
    lv.lv_obj_set_width(readouts, lv.lv_pct(100));
    lv.lv_obj_set_flex_grow(readouts, 1);
    lv.lv_obj_set_flex_flow(readouts, lv.LV_FLEX_FLOW_ROW);
    lv.lv_obj_set_flex_align(readouts, lv.LV_FLEX_ALIGN_SPACE_BETWEEN, lv.LV_FLEX_ALIGN_END, lv.LV_FLEX_ALIGN_END);

    meters(readouts);
    speed(readouts);
    gearAndClock(readouts);
}

fn scale(parent: *Obj) void {
    const row = box(parent);
    lv.lv_obj_set_size(row, lv.lv_pct(100), scale_height);
    lv.lv_obj_set_flex_flow(row, lv.LV_FLEX_FLOW_ROW);

    for ([_][*:0]const u8{ "0", "2", "4", "6", "8" }) |text| {
        lv.lv_obj_set_flex_grow(label(row, text, theme.font.label, theme.color.amber_dim), 1);
    }

    const last = box(row);
    lv.lv_obj_set_height(last, lv.lv_pct(100));
    lv.lv_obj_set_flex_grow(last, 1);
    lv.lv_obj_set_flex_flow(last, lv.LV_FLEX_FLOW_ROW);
    lv.lv_obj_set_flex_align(last, lv.LV_FLEX_ALIGN_SPACE_BETWEEN, lv.LV_FLEX_ALIGN_CENTER, lv.LV_FLEX_ALIGN_CENTER);
    _ = label(last, "10", theme.font.label, theme.color.red);
    _ = label(last, "x1000", theme.font.small, theme.color.amber_faint);
}

fn meters(parent: *Obj) void {
    const col = box(parent);
    lv.lv_obj_set_width(col, side_width);
    lv.lv_obj_set_flex_flow(col, lv.LV_FLEX_FLOW_COLUMN);
    lv.lv_obj_set_style_pad_row(col, meter_row_gap, main_part);
    lv.lv_obj_set_style_pad_bottom(col, meter_bottom, main_part);

    meterRow(col, "TEMP", &temp_segments);
    meterRow(col, "FUEL", &fuel_segments);
}

fn meterRow(parent: *Obj, name: [*:0]const u8, colors: []const u32) void {
    const row = box(parent);
    lv.lv_obj_set_flex_flow(row, lv.LV_FLEX_FLOW_ROW);
    lv.lv_obj_set_flex_align(row, lv.LV_FLEX_ALIGN_START, lv.LV_FLEX_ALIGN_CENTER, lv.LV_FLEX_ALIGN_CENTER);
    lv.lv_obj_set_style_pad_column(row, meter_column_gap, main_part);

    const name_label = label(row, name, theme.font.label, theme.color.amber_dim);
    lv.lv_obj_set_width(name_label, meter_label_width);
    lv.lv_obj_set_style_text_letter_space(name_label, meter_label_tracking, main_part);

    const bar = box(row);
    lv.lv_obj_set_flex_flow(bar, lv.LV_FLEX_FLOW_ROW);
    lv.lv_obj_set_style_pad_column(bar, segment_gap, main_part);
    for (colors) |color| {
        const segment = box(bar);
        lv.lv_obj_set_size(segment, segment_width, segment_height);
        lv.lv_obj_set_style_bg_color(segment, lv.lv_color_hex(color), main_part);
        lv.lv_obj_set_style_bg_opa(segment, lv.LV_OPA_COVER, main_part);
    }
}

fn speed(parent: *Obj) void {
    const row = box(parent);
    lv.lv_obj_set_flex_flow(row, lv.LV_FLEX_FLOW_ROW);
    lv.lv_obj_set_flex_align(row, lv.LV_FLEX_ALIGN_START, lv.LV_FLEX_ALIGN_END, lv.LV_FLEX_ALIGN_END);
    lv.lv_obj_set_style_pad_column(row, speed_gap, main_part);

    const value = label(row, "42", theme.font.display, theme.color.amber);
    const unit = label(row, "MPH", theme.font.unit, theme.color.amber_dim);
    lv.lv_obj_set_style_text_letter_space(unit, unit_tracking, main_part);
    for ([_]*Obj{ value, unit }) |obj| {
        lv.lv_obj_set_style_text_leading_trim(obj, lv.LV_TEXT_LEADING_TRIM_CAPITAL_BASELINE, main_part);
    }
}

fn gearAndClock(parent: *Obj) void {
    const row = box(parent);
    lv.lv_obj_set_width(row, side_width);
    lv.lv_obj_set_flex_flow(row, lv.LV_FLEX_FLOW_ROW);
    lv.lv_obj_set_flex_align(row, lv.LV_FLEX_ALIGN_END, lv.LV_FLEX_ALIGN_END, lv.LV_FLEX_ALIGN_END);
    lv.lv_obj_set_style_pad_column(row, cluster_gap, main_part);

    const clock = box(row);
    lv.lv_obj_set_flex_flow(clock, lv.LV_FLEX_FLOW_COLUMN);
    lv.lv_obj_set_flex_align(clock, lv.LV_FLEX_ALIGN_START, lv.LV_FLEX_ALIGN_END, lv.LV_FLEX_ALIGN_END);
    lv.lv_obj_set_style_pad_row(clock, clock_row_gap, main_part);
    lv.lv_obj_set_style_pad_bottom(clock, clock_bottom, main_part);
    _ = label(clock, "21:47", theme.font.value, theme.color.amber);
    _ = label(clock, "TRIP 184.2", theme.font.label, theme.color.amber_dim);

    const gear = box(row);
    lv.lv_obj_set_size(gear, gear_width, gear_height);
    lv.lv_obj_set_style_border_width(gear, gear_border, main_part);
    lv.lv_obj_set_style_border_color(gear, lv.lv_color_hex(theme.color.amber), main_part);
    lv.lv_obj_set_style_radius(gear, gear_radius, main_part);
    lv.lv_obj_set_flex_flow(gear, lv.LV_FLEX_FLOW_COLUMN);
    lv.lv_obj_set_flex_align(gear, lv.LV_FLEX_ALIGN_CENTER, lv.LV_FLEX_ALIGN_CENTER, lv.LV_FLEX_ALIGN_CENTER);
    const gear_name = label(gear, "GEAR", theme.font.small, theme.color.amber_dim);
    lv.lv_obj_set_style_text_letter_space(gear_name, gear_tracking, main_part);
    _ = label(gear, "4", theme.font.display, theme.color.amber);
}

/// A bare container: no theme styling, sized to its content, not scrollable.
fn box(parent: *Obj) *Obj {
    const obj = lv.lv_obj_create(parent).?;
    lv.lv_obj_remove_style_all(obj);
    lv.lv_obj_set_scrollable(obj, false);
    lv.lv_obj_set_size(obj, lv.LV_SIZE_CONTENT, lv.LV_SIZE_CONTENT);
    return obj;
}

fn label(parent: *Obj, text: [*:0]const u8, font: *const lv.lv_font_t, color: u32) *Obj {
    const obj = lv.lv_label_create(parent).?;
    lv.lv_label_set_text(obj, text);
    lv.lv_obj_set_style_text_font(obj, font, main_part);
    lv.lv_obj_set_style_text_color(obj, lv.lv_color_hex(color), main_part);
    return obj;
}
