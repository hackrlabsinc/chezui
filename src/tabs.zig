const std = @import("std");
const ui = @import("root.zig");

pub const Tab = struct { label: [:0]const u8, disabled: bool = false };

/// Automatically activates the focused tab. Panel content belongs to the caller.
pub const Tabs = struct {
    name: [:0]const u8,
    items: []const Tab,
    selected: usize,
    indicator: ui.Transition,

    pub fn init(name: [:0]const u8, items: []const Tab) !Tabs {
        for (items, 0..) |item, i| if (!item.disabled) {
            const start: f32 = @floatFromInt(i);
            return .{ .name = name, .items = items, .selected = i, .indicator = .{ .value = start, .target = start, .from = start } };
        };
        return error.NoEnabledTab;
    }
    pub fn select(self: *Tabs, i: usize) bool {
        if (i >= self.items.len or self.items[i].disabled) return false;
        self.selected = i;
        return true;
    }
    pub fn move(self: *Tabs, forward: bool) void {
        const n = self.items.len;
        var i = self.selected;
        for (0..n) |_| {
            i = (i + (if (forward) @as(usize, 1) else n - 1)) % n;
            if (self.select(i)) return;
        }
    }
    pub fn edge(self: *Tabs, last: bool) void {
        for (0..self.items.len) |i| if (self.select(if (last) self.items.len - 1 - i else i)) return;
    }
    pub fn tabNode(self: Tabs, i: usize, focus: bool) ui.AccessibleNode {
        return .{ .name = self.items[i].label, .role = .tab, .selected = i == self.selected, .disabled = self.items[i].disabled, .focused = focus and i == self.selected };
    }
    fn cell(self: Tabs, r: ui.Rect, i: usize) ui.Rect {
        const n: i32 = @intCast(self.items.len);
        const left = @divTrunc(r.w * @as(i32, @intCast(i)), n);
        const right = @divTrunc(r.w * @as(i32, @intCast(i + 1)), n);
        return .{ .x = r.x + left, .y = r.y, .w = right - left, .h = r.h };
    }
    pub fn hit(self: Tabs, r: ui.Rect, x: i32, y: i32) ?usize {
        for (self.items, 0..) |item, i| if (!item.disabled and self.cell(r, i).contains(x, y)) return i;
        return null;
    }
    pub fn advance(self: *Tabs, dt: u64, reduced: bool) bool {
        return self.indicator.advance(@floatFromInt(self.selected), dt, ui.duration.tabs, reduced);
    }
    pub fn draw(self: Tabs, c: anytype, r: ui.Rect, t: ui.Theme, focused: bool, hover: []const f32) void {
        c.rounded(r, 10, t.background);
        var indicator = self.cell(r, self.selected);
        indicator.x = r.x + @as(i32, @intFromFloat(@round(self.indicator.value * @as(f32, @floatFromInt(r.w)) / @as(f32, @floatFromInt(self.items.len))))) + 3;
        indicator.w -= 6;
        indicator.y += 3;
        indicator.h -= 6;
        c.shadow(indicator, 8, 2, 1, t);
        c.rounded(indicator, 8, t.raised);
        for (self.items, 0..) |item, i| {
            const box = self.cell(r, i);
            c.center(box, item.label, if (i == self.selected) t.ink else ui.blend(t.muted, t.ink, if (i < hover.len and !item.disabled) hover[i] else 0));
            if (i == self.selected) {
                const width: i32 = if (focused) 32 else 16;
                c.pill(.{ .x = box.x + @divTrunc(box.w - width, 2), .y = box.y + box.h - 6, .w = width, .h = if (focused) 3 else 2 }, if (focused) t.ink else t.accent);
            }
        }
    }
};

test "arrows and edges skip disabled tabs and wrap" {
    var tabs = try Tabs.init("Inspector", &.{ .{ .label = "Hidden", .disabled = true }, .{ .label = "Video" }, .{ .label = "Audio" } });
    try std.testing.expectEqual(1, tabs.selected);
    tabs.move(false);
    try std.testing.expectEqual(2, tabs.selected);
    tabs.move(true);
    try std.testing.expectEqual(1, tabs.selected);
    tabs.edge(true);
    try std.testing.expectEqual(2, tabs.selected);
    try std.testing.expect(!tabs.select(0));
}
