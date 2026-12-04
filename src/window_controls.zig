//! Native window controls, such as the macOS traffic lights, that stay hidden
//! until the pointer comes near them. Content beside them slides aside to make
//! room. The backend shows and hides the controls; this tracks when to.
const Rect = @import("root.zig").Rect;
const Transition = @import("motion.zig").Transition;

pub const WindowControls = struct {
    /// Where the controls sit, in window coordinates; empty while unknown.
    bounds: Rect = .{ .x = 0, .y = 0, .w = 0, .h = 0 },
    hovered: bool = false,
    reveal: Transition = .{},

    /// Extra reach around the controls and the content they share space with.
    pub const reach = 8;
    pub const duration_ms = 200;

    /// The area that reveals the controls: `content`, such as an app's wordmark,
    /// together with the controls themselves, so moving onto them keeps them shown.
    pub fn zone(self: WindowControls, content: Rect) Rect {
        const x0 = @min(content.x, self.bounds.x) - reach;
        const y0 = @min(content.y, self.bounds.y) - reach;
        const x1 = @max(content.x + content.w, self.bounds.x + self.bounds.w) + reach;
        const y1 = @max(content.y + content.h, self.bounds.y + self.bounds.h) + reach;
        return .{ .x = @max(0, x0), .y = @max(0, y0), .w = x1 - @max(0, x0), .h = y1 - @max(0, y0) };
    }

    /// Updates for a pointer at `x`, `y`. Returns whether the controls should
    /// change visibility.
    pub fn point(self: *WindowControls, content: Rect, x: i32, y: i32) bool {
        return self.set(self.zone(content).contains(x, y));
    }

    /// The pointer left the window.
    pub fn leave(self: *WindowControls) bool {
        return self.set(false);
    }

    fn set(self: *WindowControls, hovered: bool) bool {
        const changed = hovered != self.hovered;
        self.hovered = hovered;
        return changed;
    }

    pub fn advance(self: *WindowControls, delta_ms: u64, reduced: bool) bool {
        return self.reveal.advance(if (self.hovered) 1 else 0, delta_ms, duration_ms, reduced);
    }

    /// How far content at `x` moves right so it clears the controls by `gap`.
    pub fn shift(self: WindowControls, x: i32, gap: i32) i32 {
        const distance: f32 = @floatFromInt(@max(0, self.bounds.x + self.bounds.w + gap - x));
        return @intFromFloat(@round(distance * self.reveal.value));
    }
};

const std = @import("std");

test "the controls appear near the content and stay while the pointer is on them" {
    var controls = WindowControls{ .bounds = .{ .x = 20, .y = 18, .w = 52, .h = 14 } };
    const wordmark = Rect{ .x = 18, .y = 13, .w = 70, .h = 22 };
    try std.testing.expect(!controls.point(wordmark, 400, 20));
    try std.testing.expect(controls.point(wordmark, 60, 24));
    try std.testing.expect(controls.hovered);
    // Still inside the zone, a little past the wordmark's edge.
    try std.testing.expect(!controls.point(wordmark, 18 + 70 + 4, 24));
    try std.testing.expect(controls.point(wordmark, 300, 24));
    try std.testing.expect(!controls.hovered);
    _ = controls.point(wordmark, 30, 24);
    try std.testing.expect(controls.leave() and !controls.hovered);
}

test "content slides aside as the controls are revealed" {
    var controls = WindowControls{ .bounds = .{ .x = 20, .y = 18, .w = 52, .h = 14 } };
    try std.testing.expectEqual(@as(i32, 0), controls.shift(18, 12));
    _ = controls.point(.{ .x = 18, .y = 13, .w = 70, .h = 22 }, 30, 20);
    try std.testing.expect(controls.advance(100, false));
    const halfway = controls.shift(18, 12);
    try std.testing.expect(halfway > 0 and halfway < 66);
    try std.testing.expect(!controls.advance(200, false));
    try std.testing.expectEqual(@as(i32, 20 + 52 + 12 - 18), controls.shift(18, 12));
    _ = controls.leave();
    _ = controls.advance(0, true);
    try std.testing.expectEqual(@as(i32, 0), controls.shift(18, 12));
}
