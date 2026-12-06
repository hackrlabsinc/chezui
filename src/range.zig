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

/// Progress shown as a ring, for small places such as a toolbar button.
pub const ProgressRing = struct {
    label: [:0]const u8,
    /// How much is done, from 0 to 1.
    fraction: f32,

    pub fn node(self: ProgressRing) ui.AccessibleNode {
        return .{ .name = self.label, .role = .meter, .focused = false, .disabled = false, .range = .{ .min = 0, .max = 100, .value = @round(std.math.clamp(self.fraction, 0, 1) * 100) } };
    }

    pub fn draw(self: ProgressRing, c: anytype, r: ui.Rect, t: ui.Theme) void {
        const width: f32 = if (@min(r.w, r.h) >= 32) 3 else 2;
        c.ring(r, self.fraction, width, ui.blend(t.panel, t.muted, 0.35), t.ink);
    }
};

test "a progress ring reports whole percentages" {
    const ring = ProgressRing{ .label = "Exports", .fraction = 0.426 };
    try std.testing.expectEqual(@as(f64, 43), ring.node().range.?.value);
    try std.testing.expectEqual(@as(f64, 100), (ProgressRing{ .label = "", .fraction = 3 }).node().range.?.value);
}

pub const Slider = struct {
    label: [:0]const u8,
    range: Range = .{},
    step: f64 = 1,
    disabled: bool = false,
    dragging: bool = false,
    grip: ui.Transition = .{},
    /// Displayed fraction. Eases between keyboard and assistive steps; follows drags directly.
    shown: ui.Transition = .{},
    primed: bool = false,

    pub fn advance(self: *Slider, dt: u64, reduced: bool) bool {
        const target: f32 = @floatCast(self.range.fraction());
        var moving = self.grip.advance(if (self.dragging) 1 else 0, dt, ui.duration.popup, reduced);
        if (!self.primed or self.dragging) {
            self.primed = true;
            self.shown.set(target);
        } else moving = self.shown.advance(target, dt, ui.duration.popup, reduced) or moving;
        return moving;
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
        const track = ui.Rect{ .x = r.x + 10, .y = r.y + @divTrunc(r.h, 2) - 4, .w = @max(1, r.w - 20), .h = 8 };
        const fraction: f32 = if (self.primed) self.shown.value else @floatCast(self.range.fraction());
        (ui.Progress{ .fraction = fraction }).draw(c, track, t);
        const offset: i32 = @intFromFloat(@round(fraction * @as(f32, @floatFromInt(track.w))));
        const size: i32 = 18 + @as(i32, @intFromFloat(@round(3.6 * self.grip.value)));
        const half = @divTrunc(size, 2);
        const cy = track.y + 4;
        const knob = ui.Rect{ .x = track.x + offset - half, .y = cy - half, .w = size, .h = size };
        if (focused) c.pill(.{ .x = knob.x - 3, .y = knob.y - 3, .w = size + 6, .h = size + 6 }, t.ring);
        const face = if (self.disabled) t.muted else ui.knobFace(t);
        // A rim and a deeper shadow keep a light knob distinct on a light panel.
        c.shadow(knob, half, 4, 2, t);
        c.pill(.{ .x = knob.x - 1, .y = knob.y - 1, .w = size + 2, .h = size + 2 }, ui.blend(t.panel, t.shadow_color, 0.22));
        ui.raisedFace(c, knob, half, face, t, 2.5);
        const dimple = @divTrunc(size, 3);
        ui.recessed(c, .{ .x = knob.x + half - @divTrunc(dimple, 2), .y = knob.y + half - @divTrunc(dimple, 2) - 1, .w = dimple, .h = dimple }, @divTrunc(dimple, 2), ui.blend(face, t.shadow_color, 0.06), t);
    }
};
