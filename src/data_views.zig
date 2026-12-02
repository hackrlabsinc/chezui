const std = @import("std");
const ui = @import("root.zig");

pub const ScrollArea = struct {
    rows: []const [:0]const u8,
    first: usize = 0,
    visible: usize = 4,
    grab: ?i32 = null,
    /// Scroll position in rows, easing toward `first`.
    position: ui.Transition = .{},
    /// Scrollbar opacity: hidden until hovered or scrolled, as in Coss.
    bar: ui.Transition = .{},
    idle_ms: u64 = 0,

    const row_height = 30;

    fn travel(self: ScrollArea) usize {
        return self.rows.len -| self.visible;
    }
    fn thumb(self: ScrollArea, r: ui.Rect) ?ui.Rect {
        if (self.rows.len <= self.visible) return null;
        const h = @max(4, @divTrunc(@as(i32, @intCast(self.visible)) * r.h, @as(i32, @intCast(self.rows.len))));
        const y: i32 = @intFromFloat(@round(self.position.value * @as(f32, @floatFromInt(r.h - h)) / @as(f32, @floatFromInt(self.travel()))));
        return .{ .x = r.x + r.w - 8, .y = r.y + y, .w = 5, .h = h };
    }
    pub fn begin(self: *ScrollArea, r: ui.Rect, x: i32, y: i32) bool {
        const knob = self.thumb(r) orelse return false;
        if (!r.contains(x, y) or x < knob.x - 6) return false;
        self.grab = if (y >= knob.y and y < knob.y + knob.h) y - knob.y else @divTrunc(knob.h, 2);
        self.drag(r, y);
        return true;
    }
    /// Dragging tracks the pointer directly, without easing.
    pub fn drag(self: *ScrollArea, r: ui.Rect, y: i32) void {
        const offset = self.grab orelse return;
        const knob = self.thumb(r) orelse return;
        const span = @max(1, r.h - knob.h);
        const fraction = std.math.clamp(@as(f32, @floatFromInt(y - r.y - offset)) / @as(f32, @floatFromInt(span)), 0, 1);
        const position = fraction * @as(f32, @floatFromInt(self.travel()));
        self.first = @intFromFloat(@round(position));
        self.position.set(position);
        self.idle_ms = 0;
    }
    pub fn scroll(self: *ScrollArea, forward: bool, n: usize) void {
        self.first = if (forward) @min(self.first +| n, self.travel()) else self.first -| n;
        self.idle_ms = 0;
    }
    pub fn advance(self: *ScrollArea, dt: u64, hovering: bool, reduced: bool) bool {
        var moving = self.position.advance(@floatFromInt(self.first), dt, ui.duration.popup, reduced);
        const active = hovering or moving or self.grab != null;
        if (active) self.idle_ms = 0 else self.idle_ms +|= dt;
        const show = active or self.idle_ms < ui.duration.scrollbar_hide_delay;
        moving = self.bar.advance(if (show) 1 else 0, dt, if (show) ui.duration.scrollbar_in else ui.duration.popup, reduced) or moving;
        return moving or (self.bar.value > 0 and !show) or (!active and self.idle_ms < ui.duration.scrollbar_hide_delay);
    }
    pub fn draw(self: ScrollArea, c: anytype, r: ui.Rect, t: ui.Theme) void {
        c.rounded(r, 8, t.panel);
        const clipped = c.clipTo(r);
        defer clipped.unclip(c);
        const top: usize = @intFromFloat(@floor(self.position.value));
        const shift = self.position.value - @as(f32, @floatFromInt(top));
        for (top..@min(self.rows.len, top + self.visible + 1)) |i| {
            const y = @as(f32, @floatFromInt(i - top)) - shift;
            clipped.text(r.x + 12, r.y + 8 + @as(i32, @intFromFloat(@round(y * row_height))), self.rows[i], t.ink);
        }
        if (self.thumb(r)) |knob| {
            var bar = clipped;
            bar.opacity *= self.bar.value;
            bar.pill(knob, t.muted);
        }
    }
};
pub const Sidebar = struct {
    labels: []const [:0]const u8,
    expanded: bool = true,
    selected: usize = 0,
    focus: usize = 0,
    /// Coss sidebars collapse over 200 ms, linearly.
    open: ui.Transition = .{ .value = 1, .from = 1, .target = 1, .ease = ui.Ease.linear },
    pub fn count(self: Sidebar) usize {
        return if (self.expanded) self.labels.len + 1 else 1;
    }
    pub fn activate(self: *Sidebar, i: usize) void {
        if (i >= self.count()) return;
        self.focus = i;
        if (i == 0) self.expanded = !self.expanded else self.selected = i - 1;
    }
    pub fn advance(self: *Sidebar, dt: u64, reduced: bool) bool {
        return self.open.advance(if (self.expanded) 1 else 0, dt, ui.duration.sidebar, reduced);
    }
    pub fn label(self: Sidebar, i: usize) [:0]const u8 {
        return if (i == 0) (if (self.expanded) "Hide tracks" else "Show tracks") else self.labels[i - 1];
    }
    pub fn row(_: Sidebar, r: ui.Rect, i: usize) ui.Rect {
        return .{ .x = r.x + 4, .y = r.y + 4 + @as(i32, @intCast(i)) * 30, .w = r.w - 8, .h = 28 };
    }
    pub fn draw(self: Sidebar, c: anytype, r: ui.Rect, t: ui.Theme, focused: bool) void {
        const rest: f32 = @floatFromInt(self.labels.len * 30);
        var panel = r;
        // Collapsed, the panel ends 4 px below the header row, so no track row shows beneath it.
        panel.h = 36 + @as(i32, @intFromFloat(@round(rest * self.open.value)));
        c.rounded(panel, 8, t.raised);
        const clipped = c.clipTo(panel);
        defer clipped.unclip(c);
        for (0..self.labels.len + 1) |i| {
            const cell = self.row(r, i);
            if (i == self.selected + 1) clipped.rounded(cell, 5, t.panel);
            clipped.text(cell.x + 8, cell.y + 4, self.label(i), t.ink);
            if (focused and self.focus == i) clipped.pill(.{ .x = cell.x, .y = cell.y + 5, .w = 3, .h = 18 }, t.accent);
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
