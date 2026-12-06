const std = @import("std");
const ui = @import("root.zig");

pub const Select = struct {
    pub const Option = struct { label: [:0]const u8, disabled: bool = false };
    name: [:0]const u8,
    options: []const Option,
    selected: usize,
    active: usize,
    opened: bool = false,
    reveal: ui.Transition = .{},

    pub fn init(name: [:0]const u8, options: []const Option) !Select {
        for (options, 0..) |option, i| if (!option.disabled) return .{ .name = name, .options = options, .selected = i, .active = i };
        return error.NoEnabledOption;
    }
    /// Coss selects open and close without a transition, so `reveal` jumps
    /// with them and hosts don't need to advance it.
    pub fn open(self: *Select) void {
        self.active = self.selected;
        self.opened = true;
        self.reveal.set(1);
    }
    pub fn cancel(self: *Select) void {
        self.active = self.selected;
        self.opened = false;
        self.reveal.set(0);
    }
    pub fn commit(self: *Select, i: usize) bool {
        if (!self.opened or i >= self.options.len or self.options[i].disabled) return false;
        self.selected = i;
        self.cancel();
        return true;
    }
    pub fn move(self: *Select, forward: bool) void {
        if (!self.opened) return;
        var i = self.active;
        for (0..self.options.len) |_| {
            i = (i + if (forward) @as(usize, 1) else self.options.len - 1) % self.options.len;
            if (!self.options[i].disabled) {
                self.active = i;
                return;
            }
        }
    }
    pub fn edge(self: *Select, last: bool) void {
        if (!self.opened) return;
        for (0..self.options.len) |n| {
            const i = if (last) self.options.len - 1 - n else n;
            if (!self.options[i].disabled) {
                self.active = i;
                return;
            }
        }
    }
    pub fn node(self: Select, focused: bool) ui.AccessibleNode {
        return .{ .name = self.name, .role = .select, .expanded = self.opened, .focused = focused and !self.opened, .disabled = false };
    }
    pub fn optionNode(self: Select, i: usize, focused: bool) ui.AccessibleNode {
        return .{ .name = self.options[i].label, .role = .option, .selected = i == self.selected, .focused = focused and self.opened and i == self.active, .disabled = self.options[i].disabled };
    }
    pub fn popup(self: Select, trigger: ui.Rect, bottom: i32) ui.Rect {
        const height: i32 = @as(i32, @intCast(self.options.len)) * 36 + 8;
        const below = trigger.y + trigger.h + 6;
        return .{ .x = trigger.x, .w = trigger.w, .h = height, .y = if (below + height <= bottom) below else @max(0, trigger.y - height - 6) };
    }
    fn row(p: ui.Rect, i: usize) ui.Rect {
        return .{ .x = p.x + 4, .y = p.y + 4 + @as(i32, @intCast(i)) * 36, .w = p.w - 8, .h = 36 };
    }
    pub fn hit(self: Select, p: ui.Rect, x: i32, y: i32) ?usize {
        if (self.opened) for (self.options, 0..) |option, i| if (!option.disabled and row(p, i).contains(x, y)) return i;
        return null;
    }
    pub fn draw(self: Select, c: anytype, r: ui.Rect, t: ui.Theme, focus: bool, hover: f32) void {
        if (focus and !self.opened) c.rounded(.{ .x = r.x - 2, .y = r.y - 2, .w = r.w + 4, .h = r.h + 4 }, 10, t.ring);
        ui.raisedFace(c, r, 8, ui.blend(t.raised, t.ink, hover * 0.05), t, 1.5);
        c.text(r.x + 12, r.y + 10, self.options[self.selected].label, t.ink);
        drawChevron(c, r, t, self.opened);
    }
    pub fn drawChevron(c: anytype, r: ui.Rect, t: ui.Theme, opened: bool) void {
        const cx = r.x + r.w - 19;
        const cy = r.y + @divTrunc(r.h, 2);
        const direction: i32 = if (opened) -1 else 1;
        for (0..6) |i| {
            const n: i32 = @intCast(i);
            const y = cy + (n - 3) * direction;
            c.pill(.{ .x = cx - 6 + n, .y = y, .w = 2, .h = 2 }, t.ink);
            c.pill(.{ .x = cx + 4 - n, .y = y, .w = 2, .h = 2 }, t.ink);
        }
    }
    pub fn drawPopup(self: Select, c: anytype, p: ui.Rect, t: ui.Theme) void {
        if (self.reveal.value <= 0) return;
        var box = p;
        box.y += @intFromFloat(@round((1 - self.reveal.value) * 4));
        c.shadow(box, 10, 5, 3, t);
        c.rounded(box, 10, t.panel);
        for (self.options, 0..) |option, i| {
            const cell = row(box, i);
            if (i == self.active) c.rounded(cell, 7, t.raised);
            c.text(cell.x + 10, cell.y + 9, option.label, if (option.disabled) t.muted else t.ink);
            if (i == self.selected) c.center(.{ .x = cell.x + cell.w - 32, .y = cell.y, .w = 24, .h = cell.h }, "✓", t.ink);
        }
    }
};

test "an opened select shows its options without the host animating it" {
    var select = try Select.init("Frame rate", &.{ .{ .label = "24" }, .{ .label = "30" } });
    select.open();
    try std.testing.expectEqual(@as(f32, 1), select.reveal.value);
    try std.testing.expect(select.commit(1));
    try std.testing.expectEqual(@as(f32, 0), select.reveal.value);
}
