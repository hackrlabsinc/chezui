const ui = @import("root.zig");

/// A list of actions that opens from a button or a right click. Items with a
/// value in `checked` are on/off choices; those that are on show a check mark.
pub const Menu = struct {
    labels: []const [:0]const u8,
    checked: []const ?bool = &.{},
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
        ui.Popover.panel(c, self.bounds(v), t);
        for (self.labels, 0..) |label, i| {
            const box = self.row(v, i);
            if (i == self.active) c.rounded(box, 5, t.raised);
            c.text(box.x + 10, box.y + 7, label, t.ink);
            if (self.check(i) == true) c.icon(ui.Icon.lucide.check, .{ .x = box.x + box.w - 10 - 16, .y = box.y + 8, .w = 16, .h = 16 }, t.ink);
        }
    }

    /// Whether item `i` is on, or null when it's an action.
    pub fn check(self: Menu, i: usize) ?bool {
        return if (i < self.checked.len) self.checked[i] else null;
    }

    /// Item `i` for screen readers: on/off choices are check menu items.
    pub fn node(self: Menu, i: usize, focused: bool) ui.AccessibleNode {
        const on = self.check(i);
        return .{
            .name = self.labels[i],
            .role = if (on != null) .check_menu_item else .menu_item,
            .disabled = false,
            .focused = focused and i == self.active,
            .pressed = on,
        };
    }
};

test "menu items can be on/off choices" {
    const menu = Menu{ .labels = &.{ "Add marker", "Show markers", "Snap" }, .checked = &.{ null, true, false } };
    try @import("std").testing.expect(menu.check(0) == null and menu.check(1) == true and menu.check(2) == false);
    try @import("std").testing.expect(menu.node(0, false).role == .menu_item and menu.node(1, false).role == .check_menu_item);
    try @import("std").testing.expect(menu.node(1, false).pressed == true and menu.node(2, false).pressed == false);
}
pub const ContextMenu = struct {
    pub fn open(menu: *Menu, x: i32, y: i32) void {
        menu.open(.{ .x = x, .y = y, .w = 196, .h = 0 });
    }
};
