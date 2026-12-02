const ui = @import("root.zig");
const std = @import("std");

/// Opens after the pointer rests on a trigger and closes after it leaves,
/// as Base UI tooltips and preview cards do. Keyboard focus opens immediately.
pub const HoverIntent = struct {
    open: bool = false,
    /// When the pending change takes effect, in the host's milliseconds.
    pending: ?u64 = null,

    /// Returns true when `open` changed.
    pub fn update(self: *HoverIntent, now: u64, hovering: bool, focused: bool, open_delay: u16, close_delay: u16) bool {
        const want = hovering or focused;
        if (want == self.open) {
            self.pending = null;
            return false;
        }
        if (focused) {
            self.open = true;
            self.pending = null;
            return true;
        }
        const delay = if (want) open_delay else close_delay;
        const due = self.pending orelse blk: {
            self.pending = now + delay;
            break :blk now + delay;
        };
        if (now < due) return false;
        self.open = want;
        self.pending = null;
        return true;
    }

    pub fn reset(self: *HoverIntent) void {
        self.* = .{};
    }
};

/// Anchored popup. Coss fades it in from `scale-98` around the trigger over 150 ms.
pub const Popover = struct {
    opened: bool = false,
    reveal: ui.Transition = .{},

    pub fn toggle(self: *Popover) void {
        self.opened = !self.opened;
    }
    pub fn advance(self: *Popover, visible: bool, dt: u64, reduced: bool) bool {
        return self.reveal.advance(if (visible) 1 else 0, dt, ui.duration.popup, reduced);
    }
    pub fn bounds(self: Popover, trigger: ui.Rect, viewport: ui.Rect, width: i32, height: i32) ui.Rect {
        return self.aligned(trigger, viewport, width, height, .end);
    }
    /// Places the popup below the trigger, or above when there is no room, aligned to its start or end edge.
    pub fn aligned(_: Popover, trigger: ui.Rect, viewport: ui.Rect, width: i32, height: i32, alignment: enum { start, end }) ui.Rect {
        const w = @min(width, viewport.w - 16);
        const h = @min(height, viewport.h - 16);
        const below = trigger.y + trigger.h + h + 6 <= viewport.y + viewport.h - 8;
        const x = if (alignment == .start) trigger.x else trigger.x + trigger.w - w;
        return .{
            .x = std.math.clamp(x, viewport.x + 8, viewport.x + viewport.w - w - 8),
            .y = if (below) trigger.y + trigger.h + 6 else @max(viewport.y + 8, trigger.y - h - 6),
            .w = w,
            .h = h,
        };
    }
    /// The point the popup grows from: the trigger's center on the facing edge,
    /// matching Base UI's `--transform-origin`.
    pub fn origin(_: Popover, trigger: ui.Rect, popup: ui.Rect) [2]i32 {
        const x = std.math.clamp(trigger.x + @divTrunc(trigger.w, 2), popup.x, popup.x + popup.w);
        return .{ x, if (popup.y >= trigger.y + trigger.h) popup.y else popup.y + popup.h };
    }
    /// Returns the canvas content should be drawn with.
    pub fn draw(self: Popover, c: anytype, trigger: ui.Rect, r: ui.Rect, t: ui.Theme) @TypeOf(c) {
        const o = self.origin(trigger, r);
        const surface = c.present(ui.Presence.of(self.reveal.value, 0.98, 0, 0), o[0], o[1]);
        panel(surface, r, t);
        return surface;
    }
    /// The popup surface without motion, for menus and listboxes.
    pub fn panel(c: anytype, r: ui.Rect, t: ui.Theme) void {
        c.shadow(r, 9, 4, 3, t);
        c.rounded(r, 9, t.panel);
    }
};

pub const Tooltip = struct {
    text: [:0]const u8,
    pub fn draw(self: Tooltip, c: anytype, r: ui.Rect, t: ui.Theme) void {
        c.shadow(r, 7, 2, 1, t);
        c.rounded(r, 7, t.ink);
        c.center(r, self.text, t.background);
    }
};

pub const PreviewCard = struct {
    name: [:0]const u8,
    detail: [:0]const u8,
    pub fn draw(self: PreviewCard, c: anytype, r: ui.Rect, t: ui.Theme) void {
        const content = (ui.Card{ .title = self.name }).draw(c, r, t);
        c.text(content.x, content.y, self.detail, t.muted);
    }
};

/// A temporary notification. Coss toasts rise from their edge with `scale-98`
/// over 500 ms, stay for Base UI's 5 s, pause while hovered, and pulse when
/// shown again while still visible.
pub const Toast = struct {
    message: [:0]const u8,
    timeout_ms: u64 = ui.duration.toast_timeout,
    remaining: ?u64 = null,
    reveal: ui.Transition = .{ .ease = ui.Ease.toast },
    pulse: ui.Transition = .{ .value = 1, .from = 1, .target = 1, .ease = ui.Ease.linear },

    pub fn visible(self: Toast) bool {
        return self.remaining != null;
    }
    pub fn show(self: *Toast) void {
        if (self.remaining != null) self.pulse.set(0);
        self.remaining = self.timeout_ms;
    }
    pub fn dismiss(self: *Toast) void {
        self.remaining = null;
    }
    /// Returns true while anything is still changing. Paused toasts keep their remaining time.
    pub fn advance(self: *Toast, dt: u64, paused: bool, reduced: bool) bool {
        if (self.remaining) |left| {
            if (!paused) self.remaining = if (left > dt) left - dt else null;
        }
        var moving = self.reveal.advance(if (self.remaining != null) 1 else 0, dt, ui.duration.toast, reduced);
        moving = self.pulse.advance(1, dt, 320, reduced) or moving;
        return moving or (self.remaining != null and !paused);
    }
    /// `toast-success` keyframes: 1 → 1.025 at 30% → 0.99 at 60% → 1. As in CSS,
    /// cubic-bezier(.5,1,.89,1) eases each keyframe segment separately.
    pub fn pulseScale(self: Toast) f32 {
        const stops = [_][2]f32{ .{ 0, 1 }, .{ 0.3, 1.025 }, .{ 0.6, 0.99 }, .{ 1, 1 } };
        const x = self.pulse.value;
        if (x >= 1) return 1;
        for (stops[0 .. stops.len - 1], stops[1..]) |a, b| if (x < b[0]) {
            const local = ui.Ease.pulse.at((x - a[0]) / (b[0] - a[0]));
            return a[1] + (b[1] - a[1]) * local;
        };
        return 1;
    }
    /// Draws the toast resting at `r`, entering from below by its height plus a 16 px inset.
    pub fn draw(self: Toast, c: anytype, r: ui.Rect, t: ui.Theme) void {
        if (self.reveal.value <= 0) return;
        var p = ui.Presence.of(self.reveal.value, 0.98, 0, @floatFromInt(r.h + 16));
        p.scale *= self.pulseScale();
        const surface = c.present(p, r.x + @divTrunc(r.w, 2), r.y + @divTrunc(r.h, 2));
        surface.shadow(r, 9, 3, 2, t);
        surface.rounded(r, 9, t.raised);
        surface.center(r, self.message, t.ink);
    }
};

test "hover intent waits on hover, opens instantly on focus, and lingers on leave" {
    var intent = HoverIntent{};
    try std.testing.expect(!intent.update(0, true, false, 600, 300));
    try std.testing.expect(!intent.update(599, true, false, 600, 300));
    try std.testing.expect(intent.update(600, true, false, 600, 300) and intent.open);
    try std.testing.expect(!intent.update(700, false, false, 600, 300) and intent.open);
    try std.testing.expect(intent.update(1000, false, false, 600, 300) and !intent.open);
    try std.testing.expect(intent.update(1001, false, true, 600, 300) and intent.open);
}

test "toast pauses while hovered and pulses when shown again" {
    var toast = Toast{ .message = "Saved" };
    toast.show();
    _ = toast.advance(4000, false, false);
    _ = toast.advance(4000, true, false);
    try std.testing.expect(toast.visible());
    toast.show();
    try std.testing.expect(toast.remaining.? == 5000 and toast.pulse.value == 0);
    _ = toast.advance(100, false, false);
    try std.testing.expect(toast.pulseScale() > 1);
    _ = toast.advance(5000, false, false);
    try std.testing.expect(!toast.visible());
}
