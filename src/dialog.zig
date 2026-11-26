const ui = @import("root.zig");

/// The host routes input exclusively to the open dialog and restores its
/// invoking control on close. Pass focusable children in traversal order.
pub const Dialog = struct {
    title: [:0]const u8,
    opened: bool = false,
    focus: usize = 0,
    reveal: ui.Transition = .{},

    pub fn open(self: *Dialog, initial: usize) void {
        self.focus = initial;
        self.opened = true;
    }
    pub fn close(self: *Dialog) void {
        self.opened = false;
    }
    pub fn traverse(self: *Dialog, backward: bool, count: usize) void {
        if (!self.opened or count == 0) return;
        self.focus = (self.focus + (if (backward) count - 1 else @as(usize, 1))) % count;
    }
    pub fn advance(self: *Dialog, elapsed: u64, reduced: bool) bool {
        return self.reveal.advance(if (self.opened) 1 else 0, elapsed, 150, reduced);
    }
    pub fn node(self: Dialog) ui.AccessibleNode {
        return .{ .name = self.title, .role = .dialog, .focused = false, .disabled = false };
    }
    pub fn bounds(self: Dialog, viewport: ui.Rect, width: i32, height: i32) ui.Rect {
        const w = @min(width, @max(1, viewport.w - 32));
        const h = @min(height, @max(1, viewport.h - 32));
        const dy: i32 = @intFromFloat(@round((1 - self.reveal.value) * 6));
        return .{ .x = viewport.x + @divFloor(viewport.w - w, 2), .y = viewport.y + @divFloor(viewport.h - h, 2) + dy, .w = w, .h = h };
    }
    pub fn drawSurface(self: Dialog, c: anytype, viewport: ui.Rect, panel: ui.Rect, t: ui.Theme) void {
        var scrim = c;
        scrim.opacity *= self.reveal.value * 0.42;
        scrim.rounded(viewport, 0, t.shadow_color);
        var surface = c;
        surface.opacity *= self.reveal.value;
        surface.shadow(panel, 14, 7, 4, t);
        surface.rounded(panel, 14, t.panel);
        surface.text(panel.x + 22, panel.y + 20, self.title, t.ink);
    }
};
