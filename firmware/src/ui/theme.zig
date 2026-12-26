const lv = @import("lvgl");

pub const color = struct {
    pub const background = 0x050505;
    pub const amber = 0xFFB000;
    pub const amber_dim = 0x9A7424;
    pub const amber_faint = 0x6B5320;
    pub const amber_off = 0x2A1E08;
    pub const red = 0xD2381E;
    pub const red_off = 0x3A0D0A;
};

/// Built-in Montserrat stand-ins until C4 loads Saira Condensed and Share Tech Mono.
pub const font = struct {
    pub const display = &lv.lv_font_montserrat_48;
    pub const value = &lv.lv_font_montserrat_20;
    pub const unit = &lv.lv_font_montserrat_16;
    pub const label = &lv.lv_font_montserrat_14;
    pub const small = &lv.lv_font_montserrat_12;
};
