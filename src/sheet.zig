const ui = @import("root.zig");

/// A full-height dialog at a window edge. Coss sheets fade in while sliding 32 px from that edge.
pub const Sheet = struct {
    dialog: ui.Dialog,
    edge: enum { left, right } = .right,
    width: i32 = 320,

    pub fn init(title: [:0]const u8, edge: @FieldType(Sheet, "edge")) Sheet {
        return .{ .edge = edge, .dialog = .{ .title = title, .enter_scale = 1, .enter_dx = if (edge == .right) 32 else -32 } };
    }
    pub fn bounds(self: Sheet, viewport: ui.Rect) ui.Rect {
        const width = @min(viewport.w, @max(1, self.width));
        return .{ .x = viewport.x + if (self.edge == .right) viewport.w - width else 0, .y = viewport.y, .w = width, .h = viewport.h };
    }
};
