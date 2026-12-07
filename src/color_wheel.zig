//! A color wheel, as color grading uses for shadows, midtones, and highlights:
//! a disc of hues with a puck. The puck's angle picks a hue and its distance
//! from the center how much of it; the center is none. Drag the puck, nudge it
//! with the arrow keys, or double-click to put it back in the middle.
const std = @import("std");
const ui = @import("root.zig");

pub const ColorWheel = struct {
    label: [:0]const u8,
    /// The puck, in the unit disc: x to the right, y up.
    x: f32 = 0,
    y: f32 = 0,
    dragging: bool = false,

    /// How far an arrow key moves the puck.
    pub const step = 0.05;
    /// How many slices the disc is drawn in.
    const slices = 72;

    /// The hue at `angle` radians, counterclockwise from the right: red there,
    /// green a third of a turn round, and blue two thirds.
    pub fn hue(angle: f32) [3]f32 {
        var out: [3]f32 = undefined;
        for (&out, 0..) |*o, c| o.* = 0.5 + 0.5 * @cos(angle - @as(f32, @floatFromInt(c)) * std.math.tau / 3);
        return out;
    }

    /// The disc within `r`: its center and radius.
    pub fn disc(r: ui.Rect) struct { center: [2]f32, radius: f32 } {
        const size: f32 = @floatFromInt(@min(r.w, r.h));
        return .{
            .center = .{ @as(f32, @floatFromInt(r.x)) + @as(f32, @floatFromInt(r.w)) / 2, @as(f32, @floatFromInt(r.y)) + @as(f32, @floatFromInt(r.h)) / 2 },
            .radius = size / 2 - 4,
        };
    }

    /// How far the puck is from the center, from 0 to 1.
    pub fn amount(self: ColorWheel) f32 {
        return @min(1, @sqrt(self.x * self.x + self.y * self.y));
    }

    /// The puck's angle, in degrees from 0 to 360, counterclockwise from red.
    pub fn degrees(self: ColorWheel) f32 {
        if (self.x == 0 and self.y == 0) return 0;
        return @mod(std.math.radiansToDegrees(std.math.atan2(self.y, self.x)), 360);
    }

    /// Puts the puck at `angle` degrees and `distance` from the center.
    pub fn setPolar(self: *ColorWheel, angle: f32, distance: f32) void {
        const d = std.math.clamp(distance, 0, 1);
        const a = std.math.degreesToRadians(angle);
        self.x = d * @cos(a);
        self.y = d * @sin(a);
    }

    /// Puts the puck at (x, y) in the disc, keeping it inside.
    pub fn set(self: *ColorWheel, x: f32, y: f32) void {
        const length = @sqrt(x * x + y * y);
        const k: f32 = if (length > 1) 1 / length else 1;
        self.x = x * k;
        self.y = y * k;
    }

    fn locate(self: *ColorWheel, r: ui.Rect, x: i32, y: i32) void {
        const d = disc(r);
        self.set((@as(f32, @floatFromInt(x)) - d.center[0]) / d.radius, (d.center[1] - @as(f32, @floatFromInt(y))) / d.radius);
    }

    /// Picks the puck up when (x, y) is on the disc, and puts it there.
    pub fn begin(self: *ColorWheel, r: ui.Rect, x: i32, y: i32) bool {
        const d = disc(r);
        const dx = @as(f32, @floatFromInt(x)) - d.center[0];
        const dy = @as(f32, @floatFromInt(y)) - d.center[1];
        if (dx * dx + dy * dy > (d.radius + 4) * (d.radius + 4)) return false;
        self.dragging = true;
        self.locate(r, x, y);
        return true;
    }

    pub fn drag(self: *ColorWheel, r: ui.Rect, x: i32, y: i32) void {
        if (self.dragging) self.locate(r, x, y);
    }

    pub fn end(self: *ColorWheel) void {
        self.dragging = false;
    }

    /// Moves the puck by whole steps right and up.
    pub fn nudge(self: *ColorWheel, right: f32, up: f32) void {
        self.set(self.x + right * step, self.y + up * step);
    }

    pub fn reset(self: *ColorWheel) void {
        self.x = 0;
        self.y = 0;
    }

    /// For screen readers: a group named for the wheel; its hue and amount
    /// are two sliders, from `hueNode` and `amountNode`.
    pub fn node(self: ColorWheel, focused: bool) ui.AccessibleNode {
        return .{ .name = self.label, .role = .group, .disabled = false, .focused = focused };
    }

    pub fn hueNode(self: ColorWheel, name: [:0]const u8) ui.AccessibleNode {
        return .{ .name = name, .role = .slider, .disabled = false, .focused = false, .range = .{ .min = 0, .max = 360, .value = @round(self.degrees()) }, .increment = 15 };
    }

    pub fn amountNode(self: ColorWheel, name: [:0]const u8) ui.AccessibleNode {
        return .{ .name = name, .role = .slider, .disabled = false, .focused = false, .range = .{ .min = 0, .max = 100, .value = @round(self.amount() * 100) }, .increment = 5 };
    }

    pub fn draw(self: ColorWheel, c: anytype, r: ui.Rect, t: ui.Theme, focused: bool) void {
        const d = disc(r);
        if (focused) c.dots(&.{d.center}, d.radius + 4, 0, t.ring, t.ring);
        // The rim behind the disc keeps it apart from the panel.
        c.dots(&.{d.center}, d.radius + 1.5, 0, ui.blend(t.panel, t.muted, 0.5), ui.blend(t.panel, t.muted, 0.5));
        // A fan of slices: gray in the middle, each hue at the rim.
        const middle = rgb(.{ 0.42, 0.42, 0.42 });
        var points: [slices * 3][2]f32 = undefined;
        var colors: [slices * 3]u24 = undefined;
        for (0..slices) |i| {
            const a0 = @as(f32, @floatFromInt(i)) / slices * std.math.tau;
            const a1 = @as(f32, @floatFromInt(i + 1)) / slices * std.math.tau;
            points[i * 3] = d.center;
            points[i * 3 + 1] = .{ d.center[0] + @cos(a0) * d.radius, d.center[1] - @sin(a0) * d.radius };
            points[i * 3 + 2] = .{ d.center[0] + @cos(a1) * d.radius, d.center[1] - @sin(a1) * d.radius };
            colors[i * 3] = middle;
            colors[i * 3 + 1] = rimColor(a0);
            colors[i * 3 + 2] = rimColor(a1);
        }
        c.shaded(&points, &colors);
        // Crosshairs mark the center.
        const faint = ui.blend(t.panel, t.ink, 0.25);
        c.polyline(&.{ .{ d.center[0] - d.radius, d.center[1] }, .{ d.center[0] + d.radius, d.center[1] } }, 1, faint);
        c.polyline(&.{ .{ d.center[0], d.center[1] - d.radius }, .{ d.center[0], d.center[1] + d.radius } }, 1, faint);
        const puck = [2]f32{ d.center[0] + self.x * d.radius, d.center[1] - self.y * d.radius };
        const size: f32 = if (self.dragging) 7 else 6;
        c.dots(&.{puck}, size, 2, 0xffffff, 0x1d1d1f);
    }

    fn rimColor(angle: f32) u24 {
        const h = hue(angle);
        // Muted toward gray, as a grading wheel shows hues, not pure primaries.
        return rgb(.{ 0.2 + 0.65 * h[0], 0.2 + 0.65 * h[1], 0.2 + 0.65 * h[2] });
    }

    fn rgb(v: [3]f32) u24 {
        var out: u24 = 0;
        for (v) |channel| out = out << 8 | @as(u24, @intFromFloat(@round(std.math.clamp(channel, 0, 1) * 255)));
        return out;
    }
};

test "the puck stays in the disc, and reads as a hue and an amount" {
    var wheel = ColorWheel{ .label = "Lift" };
    const r = ui.Rect{ .x = 0, .y = 0, .w = 108, .h = 108 };
    // The disc is 50 across from its center at (54, 54).
    try std.testing.expect(wheel.begin(r, 104, 54));
    try std.testing.expectApproxEqAbs(@as(f32, 1), wheel.x, 0.001);
    try std.testing.expectEqual(@as(f32, 0), wheel.degrees());
    // Dragging past the rim keeps the puck on it; up is positive y.
    wheel.drag(r, 54, -200);
    try std.testing.expectApproxEqAbs(@as(f32, 1), wheel.y, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 90), wheel.degrees(), 0.01);
    wheel.end();
    try std.testing.expect(!wheel.begin(r, 0, 0));
    wheel.reset();
    wheel.nudge(-2, 0);
    try std.testing.expectApproxEqAbs(@as(f32, 0.1), wheel.amount(), 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 180), wheel.degrees(), 0.01);
    wheel.setPolar(240, 0.5);
    try std.testing.expectApproxEqAbs(@as(f32, 240), wheel.degrees(), 0.01);
    try std.testing.expectEqual(@as(f64, 50), wheel.amountNode("Lift amount").range.?.value);
    // Red at the right, green and blue a third of a turn apart.
    for (ColorWheel.hue(0), [3]f32{ 1, 0.25, 0.25 }) |got, want| try std.testing.expectApproxEqAbs(want, got, 0.0001);
}
