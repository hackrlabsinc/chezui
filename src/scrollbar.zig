const std = @import("std");
const ui = @import("root.zig");

/// A scrollbar drawn over the right edge of a view, taking no space from it.
/// It shows when the view first appears or scrolls, and fades 350 ms later.
/// Near the pointer it widens so it's easy to grab; dragging it scrolls, and
/// the track behind it darkens to show how far it can go. The owner keeps the
/// scroll position and passes it in as a `View`.
pub const Scrollbar = struct {
    /// How visible the bar is, from 0 to 1.
    shown: ui.Transition = .{},
    /// How wide the bar is, from thin (0) to thick (1).
    wide: ui.Transition = .{},
    /// How dark the track behind the bar is, from 0 to 1, while dragging.
    track: ui.Transition = .{},
    /// Time since the bar last had a reason to show. It starts at 0, so a new
    /// bar shows when its view first appears.
    idle_ms: u64 = 0,
    /// The pointer is on the bar, or close enough to grab it.
    near: bool = false,
    /// While dragging, how far below the thumb's top the pointer holds it.
    grab: ?i32 = null,

    pub const thin = 4;
    pub const thick = 10;
    /// The gap between the bar and the view's edge.
    pub const inset = 2;
    /// How far beside the bar the pointer still reaches it, as a share of its thick width.
    pub const reach: f32 = 0.3;
    pub const hide_delay: u16 = 350;
    const shortest = 24;

    /// What the bar scrolls: the visible rectangle, how tall its content is,
    /// and how far down it's scrolled, in pixels.
    pub const View = struct {
        r: ui.Rect,
        content: i32,
        offset: f32,

        fn travel(v: View) i32 {
            return v.content - v.r.h;
        }
    };

    fn thumbHeight(v: View) i32 {
        return @min(v.r.h, @max(shortest, @divTrunc(v.r.h * v.r.h, @max(1, v.content))));
    }

    /// The thumb at `width` pixels wide, or null when everything fits.
    fn thumbAt(v: View, width: i32) ?ui.Rect {
        if (v.travel() <= 0) return null;
        const h = thumbHeight(v);
        const fraction = std.math.clamp(v.offset / @as(f32, @floatFromInt(v.travel())), 0, 1);
        const y = v.r.y + @as(i32, @intFromFloat(@round(fraction * @as(f32, @floatFromInt(v.r.h - h)))));
        return .{ .x = v.r.x + v.r.w - inset - width, .y = y, .w = width, .h = h };
    }

    /// The thumb as it's drawn now, between thin and thick.
    pub fn thumb(self: Scrollbar, v: View) ?ui.Rect {
        const width: i32 = thin + @as(i32, @intFromFloat(@round(@as(f32, thick - thin) * self.wide.value)));
        return thumbAt(v, width);
    }

    /// Where the pointer reaches the bar: its thick width and a little beside it.
    pub fn zone(v: View) ui.Rect {
        const w = thick + inset + @as(i32, @intFromFloat(@ceil(@as(f32, thick) * reach)));
        return .{ .x = v.r.x + v.r.w - w, .y = v.r.y, .w = w, .h = v.r.h };
    }

    /// The column the thumb travels in, which darkens while dragging.
    fn trackRect(v: View) ui.Rect {
        return .{ .x = v.r.x + v.r.w - inset - thick, .y = v.r.y, .w = thick, .h = v.r.h };
    }

    /// Shows the bar again, such as when its view appears or scrolls.
    pub fn show(self: *Scrollbar) void {
        self.idle_ms = 0;
    }

    /// Follows the pointer. Returns whether the bar's state changed.
    pub fn point(self: *Scrollbar, v: View, x: i32, y: i32) bool {
        const now = v.travel() > 0 and zone(v).contains(x, y);
        const changed = now != self.near;
        self.near = now;
        return changed;
    }

    /// The pointer left the view.
    pub fn leave(self: *Scrollbar) bool {
        const changed = self.near;
        self.near = false;
        return changed;
    }

    /// A press at (x, y). On the thumb, it picks the thumb up; elsewhere on
    /// the bar it centers the thumb there. Returns the new scroll offset, or
    /// null when the press isn't on the bar.
    pub fn begin(self: *Scrollbar, v: View, x: i32, y: i32) ?f32 {
        if (v.travel() <= 0 or !zone(v).contains(x, y)) return null;
        const knob = thumbAt(v, thick).?;
        self.grab = if (y >= knob.y and y < knob.y + knob.h) y - knob.y else @divTrunc(knob.h, 2);
        self.near = true;
        return self.offsetAt(v, y);
    }

    /// The scroll offset for the pointer at `y` while dragging, or null when not dragging.
    pub fn drag(self: *Scrollbar, v: View, y: i32) ?f32 {
        if (self.grab == null) return null;
        return self.offsetAt(v, y);
    }

    fn offsetAt(self: Scrollbar, v: View, y: i32) f32 {
        const span = @max(1, v.r.h - thumbHeight(v));
        const top = y - (self.grab orelse 0) - v.r.y;
        const fraction = std.math.clamp(@as(f32, @floatFromInt(top)) / @as(f32, @floatFromInt(span)), 0, 1);
        return fraction * @as(f32, @floatFromInt(v.travel()));
    }

    pub fn end(self: *Scrollbar) void {
        self.grab = null;
    }

    pub fn dragging(self: Scrollbar) bool {
        return self.grab != null;
    }

    /// Moves the bar's animations on by `dt` milliseconds. Returns whether it
    /// needs another frame, including while it waits to hide.
    pub fn advance(self: *Scrollbar, dt: u64, reduced: bool) bool {
        const active = self.near or self.grab != null;
        if (active) self.idle_ms = 0 else self.idle_ms +|= dt;
        const visible = active or self.idle_ms < hide_delay;
        var moving = self.shown.advance(if (visible) 1 else 0, dt, if (visible) ui.duration.scrollbar_in else ui.duration.popup, reduced);
        moving = self.wide.advance(if (active) 1 else 0, dt, ui.duration.popup, reduced) or moving;
        moving = self.track.advance(if (self.grab != null) 1 else 0, dt, ui.duration.popup, reduced) or moving;
        return moving or (!active and self.idle_ms < hide_delay);
    }

    pub fn draw(self: Scrollbar, c: anytype, v: View, t: ui.Theme) void {
        const knob = self.thumb(v) orelse return;
        if (self.shown.value <= 0) return;
        var faded = c;
        faded.opacity *= self.shown.value;
        if (self.track.value > 0) {
            var shade = faded;
            shade.opacity *= 0.08 * self.track.value;
            shade.pill(trackRect(v), 0x000000);
        }
        const strength = 0.45 + 0.25 * @max(self.wide.value, self.track.value);
        faded.pill(knob, ui.blend(t.panel, t.muted, strength));
    }
};

fn settle(bar: *Scrollbar, ms: u64) void {
    var left = ms;
    while (left > 0) : (left -|= 16) _ = bar.advance(16, false);
}

test "a new bar shows, then fades once the hide delay passes" {
    var bar = Scrollbar{};
    settle(&bar, 100);
    try std.testing.expectEqual(@as(f32, 1), bar.shown.value);
    settle(&bar, 600);
    try std.testing.expectEqual(@as(f32, 0), bar.shown.value);
    try std.testing.expect(!bar.advance(16, false));
    bar.show();
    try std.testing.expect(bar.advance(16, false));
}

test "the bar widens near the pointer and drags the view" {
    const v = Scrollbar.View{ .r = .{ .x = 0, .y = 0, .w = 200, .h = 100 }, .content = 400, .offset = 0 };
    var bar = Scrollbar{};
    // Inside the reach beside the bar, but not on it.
    try std.testing.expect(bar.point(v, 200 - Scrollbar.inset - Scrollbar.thick - 2, 50));
    settle(&bar, 300);
    try std.testing.expectEqual(@as(i32, Scrollbar.thick), bar.thumb(v).?.w);
    // Away from the bar, it narrows again.
    try std.testing.expect(bar.point(v, 100, 50) and !bar.near);
    // Picking up the thumb at its top keeps the view still, and dragging to
    // the bottom scrolls to the end.
    try std.testing.expectEqual(@as(f32, 0), bar.begin(v, 195, 0).?);
    try std.testing.expectEqual(@as(f32, 300), bar.drag(v, 500).?);
    settle(&bar, 300);
    try std.testing.expectEqual(@as(f32, 1), bar.track.value);
    bar.end();
    try std.testing.expect(bar.drag(v, 50) == null);
    // A press on the track centers the thumb there.
    try std.testing.expectApproxEqAbs(@as(f32, 150), bar.begin(v, 195, 50).?, 3);
    // Away from the bar, or with nothing to scroll, it's not the bar's.
    try std.testing.expect(bar.begin(v, 50, 50) == null);
    try std.testing.expect(bar.begin(.{ .r = v.r, .content = 80, .offset = 0 }, 195, 50) == null);
}
