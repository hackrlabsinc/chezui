//! Tone curves, as color grading draws them: points from (0, 0) to (1, 1)
//! joined smoothly, and an editor to shape them. Between points the curve
//! never overshoots, so a curve that only rises never dips.
const std = @import("std");
const ui = @import("root.zig");

pub const Curve = struct {
    pub const max_points = 16;
    /// Points closer together than this, across, can't both be on the curve.
    pub const min_gap = 0.02;

    /// Sorted across; the first and last are the curve's ends.
    points: [max_points][2]f32 = .{ .{ 0, 0 }, .{ 1, 1 } } ++ @as([max_points - 2][2]f32, @splat(.{ 0, 0 })),
    len: usize = 2,

    pub fn slice(self: *const Curve) []const [2]f32 {
        return self.points[0..self.len];
    }

    /// Whether the curve leaves values as they are.
    pub fn isIdentity(self: Curve) bool {
        for (self.slice()) |p| if (@abs(p[0] - p[1]) > 1e-6) return false;
        return true;
    }

    /// The curve's value at `x`, from 0 to 1: monotone cubic between points
    /// (Fritsch and Carlson), and level past the ends.
    pub fn at(self: Curve, x: f32) f32 {
        const p = self.slice();
        if (x <= p[0][0]) return p[0][1];
        if (x >= p[p.len - 1][0]) return p[p.len - 1][1];
        var i: usize = 0;
        while (i + 2 < p.len and x > p[i + 1][0]) i += 1;
        const h = p[i + 1][0] - p[i][0];
        const t = (x - p[i][0]) / h;
        const m0 = self.tangent(i);
        const m1 = self.tangent(i + 1);
        const t2 = t * t;
        const t3 = t2 * t;
        const y = (2 * t3 - 3 * t2 + 1) * p[i][1] + (t3 - 2 * t2 + t) * h * m0 + (-2 * t3 + 3 * t2) * p[i + 1][1] + (t3 - t2) * h * m1;
        return std.math.clamp(y, 0, 1);
    }

    /// The slope at point `i`, limited so the curve doesn't overshoot.
    fn tangent(self: Curve, i: usize) f32 {
        const p = self.slice();
        const before = if (i > 0) slope(p[i - 1], p[i]) else null;
        const after = if (i + 1 < p.len) slope(p[i], p[i + 1]) else null;
        const a = before orelse return after.?;
        const b = after orelse return a;
        // A peak or a valley is flat there.
        if (a * b <= 0) return 0;
        // The harmonic mean keeps each side's slope within three times its secant.
        return 2 * a * b / (a + b);
    }

    fn slope(a: [2]f32, b: [2]f32) f32 {
        return (b[1] - a[1]) / @max(b[0] - a[0], 1e-6);
    }

    /// Adds a point at (x, y), unless one is too close across or the curve is
    /// full. Returns where it went.
    pub fn add(self: *Curve, x: f32, y: f32) ?usize {
        if (self.len == max_points) return null;
        const cx = std.math.clamp(x, 0, 1);
        var i: usize = 0;
        while (i < self.len and self.points[i][0] < cx) i += 1;
        if (i == 0 or i == self.len) return null;
        if (cx - self.points[i - 1][0] < min_gap or self.points[i][0] - cx < min_gap) return null;
        std.mem.copyBackwards([2]f32, self.points[i + 1 .. self.len + 1], self.points[i..self.len]);
        self.points[i] = .{ cx, std.math.clamp(y, 0, 1) };
        self.len += 1;
        return i;
    }

    /// Moves point `i` to (x, y), keeping it between its neighbors across.
    /// The ends stay at the left and right edges.
    pub fn move(self: *Curve, i: usize, x: f32, y: f32) void {
        if (i >= self.len) return;
        const left: f32 = if (i == 0) 0 else self.points[i - 1][0] + min_gap;
        const right: f32 = if (i == self.len - 1) 1 else self.points[i + 1][0] - min_gap;
        const across = if (i == 0) 0 else if (i == self.len - 1) 1 else std.math.clamp(x, left, right);
        self.points[i] = .{ across, std.math.clamp(y, 0, 1) };
    }

    /// Removes point `i`; the ends stay.
    pub fn remove(self: *Curve, i: usize) void {
        if (i == 0 or i >= self.len - 1) return;
        std.mem.copyForwards([2]f32, self.points[i .. self.len - 1], self.points[i + 1 .. self.len]);
        self.len -= 1;
    }
};

/// Draws a curve over a grid, and lets people add, drag, and remove points.
/// Click the line or the space around it to add a point there, drag a point
/// to move it, and double-click one to remove it.
pub const CurveEditor = struct {
    label: [:0]const u8,
    /// The point being dragged, or chosen with the keyboard.
    active: ?usize = null,
    dragging: bool = false,

    /// How close, in pixels, the pointer must be to take a point.
    const reach = 9;
    const inset = 6;

    /// The square the curve is drawn in, within `r`.
    pub fn plot(r: ui.Rect) ui.Rect {
        return .{ .x = r.x + inset, .y = r.y + inset, .w = @max(1, r.w - 2 * inset), .h = @max(1, r.h - 2 * inset) };
    }

    fn toScreen(r: ui.Rect, p: [2]f32) [2]f32 {
        const box = plot(r);
        return .{ @as(f32, @floatFromInt(box.x)) + p[0] * @as(f32, @floatFromInt(box.w)), @as(f32, @floatFromInt(box.y + box.h)) - p[1] * @as(f32, @floatFromInt(box.h)) };
    }

    fn toCurve(r: ui.Rect, x: i32, y: i32) [2]f32 {
        const box = plot(r);
        return .{
            std.math.clamp(@as(f32, @floatFromInt(x - box.x)) / @as(f32, @floatFromInt(box.w)), 0, 1),
            std.math.clamp(@as(f32, @floatFromInt(box.y + box.h - y)) / @as(f32, @floatFromInt(box.h)), 0, 1),
        };
    }

    /// The point of `curve` within reach of (x, y), if any.
    pub fn pointAt(r: ui.Rect, curve: Curve, x: i32, y: i32) ?usize {
        var best: ?usize = null;
        var best_distance: f32 = reach * reach;
        for (curve.slice(), 0..) |p, i| {
            const s = toScreen(r, p);
            const dx = s[0] - @as(f32, @floatFromInt(x));
            const dy = s[1] - @as(f32, @floatFromInt(y));
            if (dx * dx + dy * dy <= best_distance) {
                best = i;
                best_distance = dx * dx + dy * dy;
            }
        }
        return best;
    }

    /// A press at (x, y): picks a point up, adds one there, or with `double`
    /// removes the point there. Returns whether the curve's area was pressed.
    pub fn begin(self: *CurveEditor, r: ui.Rect, curve: *Curve, x: i32, y: i32, double: bool) bool {
        if (!r.contains(x, y)) return false;
        if (pointAt(r, curve.*, x, y)) |i| {
            if (double) {
                curve.remove(i);
                self.active = null;
                return true;
            }
            self.active = i;
            self.dragging = true;
            return true;
        }
        const p = toCurve(r, x, y);
        self.active = curve.add(p[0], p[1]);
        self.dragging = self.active != null;
        return true;
    }

    pub fn drag(self: *CurveEditor, r: ui.Rect, curve: *Curve, x: i32, y: i32) void {
        if (!self.dragging) return;
        const i = self.active orelse return;
        const p = toCurve(r, x, y);
        curve.move(i, p[0], p[1]);
    }

    pub fn end(self: *CurveEditor) void {
        self.dragging = false;
    }

    /// Chooses the next or previous point with the keyboard.
    pub fn choose(self: *CurveEditor, curve: Curve, forward: bool) void {
        const i = self.active orelse 0;
        self.active = if (forward) @min(i + 1, curve.len - 1) else i -| 1;
    }

    /// Moves the chosen point by `dx` and `dy`, as arrow keys do.
    pub fn nudge(self: *CurveEditor, curve: *Curve, dx: f32, dy: f32) void {
        const i = self.active orelse return;
        if (i >= curve.len) return;
        curve.move(i, curve.points[i][0] + dx, curve.points[i][1] + dy);
    }

    /// For screen readers: the chosen point's output, from 0 to 100.
    pub fn node(self: CurveEditor, curve: Curve, focused: bool) ui.AccessibleNode {
        const i = @min(self.active orelse 0, curve.len - 1);
        return .{ .name = self.label, .role = .slider, .disabled = false, .focused = focused, .range = .{ .min = 0, .max = 100, .value = @round(curve.points[i][1] * 100) }, .increment = 1 };
    }

    pub fn draw(self: CurveEditor, c: anytype, r: ui.Rect, curve: Curve, rgb: u24, t: ui.Theme, focused: bool) void {
        if (focused) c.rounded(.{ .x = r.x - 3, .y = r.y - 3, .w = r.w + 6, .h = r.h + 6 }, 9, t.ring);
        c.rounded(r, 6, ui.blend(t.panel, t.background, 0.5));
        const box = plot(r);
        const grid = ui.blend(t.panel, t.muted, 0.25);
        for (1..4) |q| {
            const f = @as(f32, @floatFromInt(q)) / 4;
            c.polyline(&.{ toScreen(r, .{ f, 0 }), toScreen(r, .{ f, 1 }) }, 1, grid);
            c.polyline(&.{ toScreen(r, .{ 0, f }), toScreen(r, .{ 1, f }) }, 1, grid);
        }
        c.polyline(&.{ toScreen(r, .{ 0, 0 }), toScreen(r, .{ 1, 1 }) }, 1, ui.blend(t.panel, t.muted, 0.45));
        // The curve, a point every few pixels across.
        const steps: usize = @intCast(std.math.clamp(@divTrunc(box.w, 3), 8, 128));
        var line: [129][2]f32 = undefined;
        for (0..steps + 1) |k| {
            const x = @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(steps));
            line[k] = toScreen(r, .{ x, curve.at(x) });
        }
        c.polyline(line[0 .. steps + 1], 2, rgb);
        var dots: [Curve.max_points][2]f32 = undefined;
        for (curve.slice(), 0..) |p, i| dots[i] = toScreen(r, p);
        c.dots(dots[0..curve.len], 4.5, 1.5, t.panel, rgb);
        if (self.active) |i| if (i < curve.len) c.dots(&.{dots[i]}, 6, 2, rgb, 0xffffff);
    }
};

test "curves pass through their points without overshooting" {
    var curve = Curve{};
    try std.testing.expect(curve.isIdentity());
    try std.testing.expectApproxEqAbs(@as(f32, 0.3), curve.at(0.3), 1e-5);
    // An S curve: darker shadows, brighter highlights, still rising throughout.
    _ = curve.add(0.25, 0.15).?;
    _ = curve.add(0.75, 0.85).?;
    try std.testing.expectApproxEqAbs(@as(f32, 0.15), curve.at(0.25), 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), curve.at(0.5), 1e-3);
    var previous: f32 = 0;
    for (0..101) |k| {
        const v = curve.at(@as(f32, @floatFromInt(k)) / 100);
        try std.testing.expect(v >= previous - 1e-6);
        previous = v;
    }
    // Points too close across, or past the ends, aren't added.
    try std.testing.expect(curve.add(0.255, 0.5) == null);
    try std.testing.expect(curve.add(0, 0.5) == null);
    // Moving keeps order, and the ends stay at the edges.
    curve.move(1, 0.9, 0.2);
    try std.testing.expect(curve.points[1][0] < curve.points[2][0]);
    curve.move(0, 0.5, 0.1);
    try std.testing.expectEqual([2]f32{ 0, 0.1 }, curve.points[0]);
    curve.remove(0);
    try std.testing.expectEqual(@as(usize, 4), curve.len);
    curve.remove(1);
    try std.testing.expectEqual(@as(usize, 3), curve.len);
}

test "the editor adds, drags, and removes points" {
    var curve = Curve{};
    var editor = CurveEditor{ .label = "Master" };
    const r = ui.Rect{ .x = 0, .y = 0, .w = 112, .h = 112 };
    // The plot is 100 across from (6, 6); pressing at its middle adds a point.
    try std.testing.expect(editor.begin(r, &curve, 56, 56, false));
    try std.testing.expect(editor.active.? == 1 and curve.len == 3);
    editor.drag(r, &curve, 56, 36);
    try std.testing.expectApproxEqAbs(@as(f32, 0.7), curve.points[1][1], 0.01);
    editor.end();
    try std.testing.expect(editor.begin(r, &curve, 56, 36, true));
    try std.testing.expect(curve.isIdentity() and curve.len == 2);
    try std.testing.expect(!editor.begin(r, &curve, 200, 200, false));
}
