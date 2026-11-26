const ui = @import("root.zig");
const std = @import("std");

pub const Popover = struct {
    opened: bool = false,
    pub fn toggle(self: *Popover) void {
        self.opened = !self.opened;
    }
    pub fn bounds(_: Popover, trigger: ui.Rect, viewport: ui.Rect, width: i32, height: i32) ui.Rect {
        const w = @min(width, viewport.w - 16);
        const h = @min(height, viewport.h - 16);
        return .{ .x = std.math.clamp(trigger.x + trigger.w - w, viewport.x + 8, viewport.x + viewport.w - w - 8), .y = if (trigger.y + trigger.h + h + 6 <= viewport.y + viewport.h - 8) trigger.y + trigger.h + 6 else @max(viewport.y + 8, trigger.y - h - 6), .w = w, .h = h };
    }
    pub fn draw(_: Popover, c: anytype, r: ui.Rect, t: ui.Theme) void {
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
pub const Toast = struct {
    message: [:0]const u8,
    duration_ms: u64 = 3500,
    deadline: ?u64 = null,
    pub fn show(self: *Toast, now: u64) void {
        self.deadline = now +| self.duration_ms;
    }
    pub fn advance(self: *Toast, now: u64) bool {
        if (self.deadline) |deadline| if (now >= deadline) {
            self.deadline = null;
            return true;
        };
        return false;
    }
    pub fn draw(self: Toast, c: anytype, r: ui.Rect, t: ui.Theme) void {
        if (self.deadline == null) return;
        c.shadow(r, 9, 3, 2, t);
        c.rounded(r, 9, t.raised);
        c.center(r, self.message, t.ink);
    }
};
