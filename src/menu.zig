const ui = @import("root.zig");

pub const Menu = struct {
    labels: []const [:0]const u8,
    anchor: ?ui.Rect = null,
    active: usize = 0,
    pub fn open(self: *Menu, anchor: ui.Rect) void {
        if (self.labels.len == 0) return;
        self.anchor = anchor;
        self.active = 0;
    }
    pub fn move(self: *Menu, forward: bool) void {
        if (self.anchor != null) self.active = (self.active + if (forward) @as(usize, 1) else self.labels.len - 1) % self.labels.len;
    }
    pub fn bounds(self: Menu, v: ui.Rect) ui.Rect {
        return (ui.Popover{}).bounds(self.anchor.?, v, 196, @intCast(self.labels.len * 32 + 8));
    }
    pub fn row(self: Menu, v: ui.Rect, i: usize) ui.Rect {
        const r = self.bounds(v);
        return .{ .x = r.x + 4, .y = r.y + 4 + @as(i32, @intCast(i)) * 32, .w = r.w - 8, .h = 32 };
    }
    pub fn draw(self: Menu, c: anytype, v: ui.Rect, t: ui.Theme) void {
        if (self.anchor == null) return;
        (ui.Popover{}).draw(c, self.bounds(v), t);
        for (self.labels, 0..) |label, i| {
            const box = self.row(v, i);
            if (i == self.active) c.rounded(box, 5, t.raised);
            c.text(box.x + 10, box.y + 7, label, t.ink);
        }
    }
};
pub const ContextMenu = struct {
    pub fn open(menu: *Menu, x: i32, y: i32) void {
        menu.open(.{ .x = x, .y = y, .w = 196, .h = 0 });
    }
};
