const ui = @import("root.zig");

/// The host routes input exclusively to the open dialog and restores its
/// invoking control on close. Pass focusable children in traversal order.
pub const Dialog = struct {
    title: [:0]const u8,
    opened: bool = false,
    focus: usize = 0,
    reveal: ui.Transition = .{},
    /// Entry and exit motion. Defaults match Coss dialogs: fade with `scale-98` over 200 ms.
    enter_scale: f32 = 0.98,
    enter_dx: f32 = 0,
    enter_dy: f32 = 0,
    /// Scale from the top edge instead of the center, as Coss command palettes do.
    origin_top: bool = false,
    fade: bool = true,
    duration_ms: u16 = ui.duration.modal,
    /// Draw the title in the panel. Hidden titles still name the dialog for assistive technology.
    show_title: bool = true,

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
        return self.reveal.advance(if (self.opened) 1 else 0, elapsed, self.duration_ms, reduced);
    }
    pub fn node(self: Dialog) ui.AccessibleNode {
        return .{ .name = self.title, .role = .dialog, .focused = false, .disabled = false };
    }
    pub fn bounds(_: Dialog, viewport: ui.Rect, width: i32, height: i32) ui.Rect {
        const w = @min(width, @max(1, viewport.w - 32));
        const h = @min(height, @max(1, viewport.h - 32));
        return .{ .x = viewport.x + @divFloor(viewport.w - w, 2), .y = viewport.y + @divFloor(viewport.h - h, 2), .w = w, .h = h };
    }
    pub fn presence(self: Dialog) ui.Presence {
        var p = ui.Presence.of(self.reveal.value, self.enter_scale, self.enter_dx, self.enter_dy);
        if (!self.fade) p.opacity = if (self.reveal.value > 0) 1 else 0;
        return p;
    }
    /// Draws the `black/32` backdrop and the panel, and returns a canvas that
    /// applies the panel's presence to its content. The canvas must implement
    /// `present(Presence, origin_x, origin_y)`.
    pub fn drawSurface(self: Dialog, c: anytype, viewport: ui.Rect, panel: ui.Rect, t: ui.Theme) @TypeOf(c) {
        var scrim = c;
        scrim.opacity *= self.reveal.value * 0.32;
        scrim.rounded(viewport, 0, t.shadow_color);
        const origin_y = if (self.origin_top) panel.y else panel.y + @divTrunc(panel.h, 2);
        const surface = c.present(self.presence(), panel.x + @divTrunc(panel.w, 2), origin_y);
        surface.shadow(panel, 14, 7, 4, t);
        surface.rounded(panel, 14, t.panel);
        if (self.show_title) surface.text(panel.x + 22, panel.y + 20, self.title, t.ink);
        return surface;
    }
};
