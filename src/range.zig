const std = @import("std");
const ui = @import("root.zig");

pub const Range = struct {
    min: f64 = 0,
    max: f64 = 100,
    value: f64 = 0,
    pub fn fraction(self: Range) f64 {
        if (self.max <= self.min) return 0;
        return std.math.clamp((self.value - self.min) / (self.max - self.min), 0, 1);
    }
};

pub const Meter = struct {
    label: [:0]const u8,
    range: Range,
    pub fn node(self: Meter) ui.AccessibleNode {
        return .{ .name = self.label, .role = .meter, .focused = false, .disabled = false, .range = self.range };
    }
    pub fn draw(self: Meter, c: anytype, r: ui.Rect, t: ui.Theme) void {
        (ui.Progress{ .fraction = @floatCast(self.range.fraction()) }).draw(c, r, t);
    }
};

pub const Slider = struct {
    label: [:0]const u8,
    range: Range = .{},
    step: f64 = 1,
    disabled: bool = false,
    dragging: bool = false,
    grip: ui.Transition = .{},

    pub fn advance(self: *Slider, dt: u64, reduced: bool) bool {
        return self.grip.advance(if (self.dragging) 1 else 0, dt, ui.duration.popup, reduced);
    }

    pub fn set(self: *Slider, value: f64) void {
        if (self.disabled or !std.math.isFinite(value) or self.range.max <= self.range.min) return;
        const min = self.range.min;
        const max = self.range.max;
        const next = std.math.clamp(value, min, max);
        self.range.value = if (next == max or self.step <= 0) next else std.math.clamp(min + @round((next - min) / self.step) * self.step, min, max);
    }
    fn locate(self: *Slider, r: ui.Rect, x: i32) void {
        const fraction = std.math.clamp(@as(f64, @floatFromInt(x - r.x - 10)) / @as(f64, @floatFromInt(@max(1, r.w - 20))), 0, 1);
        self.set(self.range.min + fraction * (self.range.max - self.range.min));
    }
    pub fn begin(self: *Slider, r: ui.Rect, x: i32, y: i32) bool {
        if (self.disabled or !r.contains(x, y)) return false;
        self.dragging = true;
        self.locate(r, x);
        return true;
    }
    pub fn drag(self: *Slider, r: ui.Rect, x: i32) void {
        if (self.dragging) self.locate(r, x);
    }
    pub fn node(self: Slider, focused: bool) ui.AccessibleNode {
        return .{ .name = self.label, .role = .slider, .disabled = self.disabled, .focused = focused and !self.disabled, .range = self.range, .increment = self.step };
    }
    pub fn draw(self: Slider, c: anytype, r: ui.Rect, t: ui.Theme, focused: bool) void {
        const track = ui.Rect{ .x = r.x + 10, .y = r.y + @divTrunc(r.h, 2) - 3, .w = @max(1, r.w - 20), .h = 6 };
        (Meter{ .label = self.label, .range = self.range }).draw(c, track, t);
        const offset: i32 = @intFromFloat(@round(self.range.fraction() * @as(f64, @floatFromInt(track.w))));
        const size: i32 = 18 + @as(i32, @intFromFloat(@round(3.6 * self.grip.value)));
        const half = @divTrunc(size, 2);
        const cy = track.y + 3;
        const knob = ui.Rect{ .x = track.x + offset - half, .y = cy - half, .w = size, .h = size };
        if (focused) c.pill(.{ .x = knob.x - 3, .y = knob.y - 3, .w = size + 6, .h = size + 6 }, t.accent);
        c.shadow(knob, half, 2, 1, t);
        c.pill(knob, if (self.disabled) t.muted else t.ink);
        c.pill(.{ .x = knob.x + 2, .y = knob.y + 2, .w = size - 4, .h = size - 4 }, t.panel);
    }
};
