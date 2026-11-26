const ui = @import("root.zig");

pub const ScrollArea = struct {
    rows: []const [:0]const u8,
    first: usize = 0,
    visible: usize = 4,
    grab: ?i32 = null,
    fn thumb(self: ScrollArea, r: ui.Rect) ?ui.Rect {
        if (self.rows.len <= self.visible) return null;
        const h = @max(4, @divTrunc(@as(i32, @intCast(self.visible)) * r.h, @as(i32, @intCast(self.rows.len))));
        const travel = r.h - h;
        const y = @divTrunc(@as(i32, @intCast(self.first)) * travel, @as(i32, @intCast(self.rows.len - self.visible)));
        return .{ .x = r.x + r.w - 7, .y = r.y + y, .w = 4, .h = h };
    }
    pub fn begin(self: *ScrollArea, r: ui.Rect, x: i32, y: i32) bool {
        const knob = self.thumb(r) orelse return false;
        if (!r.contains(x, y) or x < knob.x - 6) return false;
        self.grab = if (y >= knob.y and y < knob.y + knob.h) y - knob.y else @divTrunc(knob.h, 2);
        self.drag(r, y);
        return true;
    }
    pub fn drag(self: *ScrollArea, r: ui.Rect, y: i32) void {
        const offset = self.grab orelse return;
        const knob = self.thumb(r) orelse return;
        const travel = @max(1, r.h - knob.h);
        const pos = @min(travel, @max(0, y - r.y - offset));
        self.first = @intCast(@divTrunc(pos * @as(i32, @intCast(self.rows.len - self.visible)) + @divTrunc(travel, 2), travel));
    }
    pub fn scroll(self: *ScrollArea, forward: bool, n: usize) void {
        self.first = if (forward) @min(self.first +| n, self.rows.len -| self.visible) else self.first -| n;
    }
    pub fn draw(self: ScrollArea, c: anytype, r: ui.Rect, t: ui.Theme) void {
        c.rounded(r, 8, t.panel);
        for (self.rows[self.first..@min(self.rows.len, self.first + self.visible)], 0..) |label, i| c.text(r.x + 12, r.y + 8 + @as(i32, @intCast(i)) * 30, label, t.ink);
        if (self.thumb(r)) |knob| c.pill(knob, t.muted);
    }
};
pub const Sidebar = struct {
    labels: []const [:0]const u8,
    expanded: bool = true,
    selected: usize = 0,
    focus: usize = 0,
    pub fn count(self: Sidebar) usize {
        return if (self.expanded) self.labels.len + 1 else 1;
    }
    pub fn activate(self: *Sidebar, i: usize) void {
        if (i >= self.count()) return;
        self.focus = i;
        if (i == 0) self.expanded = !self.expanded else self.selected = i - 1;
    }
    pub fn label(self: Sidebar, i: usize) [:0]const u8 {
        return if (i == 0) (if (self.expanded) "Hide tracks" else "Show tracks") else self.labels[i - 1];
    }
    pub fn row(_: Sidebar, r: ui.Rect, i: usize) ui.Rect {
        return .{ .x = r.x + 4, .y = r.y + 4 + @as(i32, @intCast(i)) * 30, .w = r.w - 8, .h = 28 };
    }
    pub fn draw(self: Sidebar, c: anytype, r: ui.Rect, t: ui.Theme, focused: bool) void {
        c.rounded(r, 8, t.raised);
        for (0..self.count()) |i| {
            const cell = self.row(r, i);
            if (i == self.selected + 1) c.rounded(cell, 5, t.panel);
            c.text(cell.x + 8, cell.y + 4, self.label(i), t.ink);
            if (focused and self.focus == i) c.pill(.{ .x = cell.x, .y = cell.y + 5, .w = 3, .h = 18 }, t.accent);
        }
    }
};
pub fn Table(comptime columns: usize) type {
    return struct {
        headers: [columns][:0]const u8,
        rows: []const [columns][:0]const u8,
        pub fn draw(self: @This(), c: anytype, r: ui.Rect, t: ui.Theme) void {
            c.rounded(r, 8, t.panel);
            for (0..self.rows.len + 1) |i| {
                const values = if (i == 0) self.headers else self.rows[i - 1];
                var row = r;
                row.y += @as(i32, @intCast(i)) * 32;
                row.h = 32;
                if (i != 0) (ui.Separator{}).draw(c, row, t);
                for (values, 0..) |value, j| {
                    const cell = (ui.Group{ .gap = 0 }).item(row, j, columns).?;
                    c.text(cell.x + 10, cell.y + 6, value, if (i == 0) t.muted else t.ink);
                }
            }
        }
    };
}
