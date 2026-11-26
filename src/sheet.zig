const ui = @import("root.zig");
pub const Sheet = struct {
    dialog: ui.Dialog,
    edge: enum { left, right } = .right,
    width: i32 = 320,
    pub fn bounds(self: Sheet, viewport: ui.Rect) ui.Rect {
        const width = @min(viewport.w, @max(1, self.width));
        const hidden: i32 = @intFromFloat(@round(@as(f32, @floatFromInt(width)) * (1 - self.dialog.reveal.value)));
        return .{ .x = viewport.x + if (self.edge == .right) viewport.w - width + hidden else -hidden, .y = viewport.y, .w = width, .h = viewport.h };
    }
};
