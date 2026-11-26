const ui = @import("root.zig");

/// Horizontal composite with roving focus. Each action has its own name and enabled state.
pub const Toolbar = struct {
    name: [:0]const u8,
    items: []const ui.Button,
    focus: usize = 0,
    pub fn move(self: *Toolbar, forward: bool) void {
        for (0..self.items.len) |_| {
            self.focus = (self.focus + (if (forward) @as(usize, 1) else self.items.len - 1)) % self.items.len;
            if (!self.items[self.focus].disabled) return;
        }
    }
    pub fn hit(self: Toolbar, r: ui.Rect, x: i32, y: i32) ?usize {
        for (self.items, 0..) |item, i| if (!item.disabled and (ui.Group{}).item(r, i, self.items.len).?.contains(x, y)) return i;
        return null;
    }
    pub fn draw(self: Toolbar, c: anytype, r: ui.Rect, t: ui.Theme, focused: bool) void {
        for (self.items, 0..) |button, i| button.draw(c, (ui.Group{}).item(r, i, self.items.len).?, t, focused and self.focus == i);
    }
};

pub const Breadcrumb = struct {
    path: []const [:0]const u8,
    current: usize,
    focus: usize = 0,
    pub fn init(path: []const [:0]const u8) !Breadcrumb {
        if (path.len == 0) return error.EmptyPath;
        return .{ .path = path, .current = path.len - 1 };
    }
    pub fn visit(self: *Breadcrumb, i: usize) bool {
        if (i >= self.current) return false;
        self.current = i;
        self.focus = if (i == 0) 0 else i - 1;
        return true;
    }
    pub fn cell(self: Breadcrumb, r: ui.Rect, i: usize) ui.Rect {
        return (ui.Group{ .gap = 14 }).item(r, i, self.current + 1).?;
    }
    pub fn draw(self: Breadcrumb, c: anytype, r: ui.Rect, t: ui.Theme, focused: bool) void {
        for (self.path[0 .. self.current + 1], 0..) |label, i| {
            const box = self.cell(r, i);
            if (i > 0) c.text(box.x - 13, box.y + 9, "/", t.muted);
            c.center(box, label, if (i == self.current) t.ink else t.accent);
            if (focused and i == self.focus and i < self.current) c.pill(.{ .x = box.x + 4, .y = box.y + box.h - 4, .w = box.w - 8, .h = 2 }, t.accent);
        }
    }
};

pub const Pagination = struct {
    pages: usize,
    current: usize = 0,
    pub fn select(self: *Pagination, i: usize) bool {
        if (i >= self.pages) return false;
        self.current = i;
        return true;
    }
    pub fn step(self: *Pagination, forward: bool) void {
        if (forward) {
            if (self.current + 1 < self.pages) self.current += 1;
        } else self.current -|= 1;
    }
};
