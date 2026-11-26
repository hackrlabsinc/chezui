const ui = @import("root.zig");

pub const Option = struct {
    label: [:0]const u8,
    checked: bool = false,
    disabled: bool = false,
    stroke: ui.Transition = .{},
};

pub const RadioGroup = Group(true);
pub const CheckboxGroup = Group(false);

fn Group(comptime exclusive: bool) type {
    return struct {
        const Self = @This();
        name: [:0]const u8,
        options: []Option,
        cursor: usize = 0,
        disabled: bool = false,

        pub fn init(name: [:0]const u8, options: []Option) Self {
            var self = Self{ .name = name, .options = options };
            var seen_checked = false;
            var first_enabled: ?usize = null;
            for (options, 0..) |*item, i| {
                if (!exclusive) _ = item.stroke.advance(if (item.checked) 1 else 0, 0, 0, true);
                if (!item.disabled and first_enabled == null) first_enabled = i;
                if (exclusive and item.checked) {
                    if (seen_checked) item.checked = false else if (!item.disabled) self.cursor = i;
                    seen_checked = true;
                }
            }
            if (!seen_checked or (options.len > 0 and options[self.cursor].disabled)) self.cursor = first_enabled orelse 0;
            return self;
        }
        pub fn activate(self: *Self, i: usize) bool {
            if (self.disabled or i >= self.options.len or self.options[i].disabled) return false;
            self.cursor = i;
            if (exclusive) {
                for (self.options, 0..) |*item, index| item.checked = index == i;
            } else self.options[i].checked = !self.options[i].checked;
            return true;
        }
        pub fn focusable(self: Self) bool {
            if (!self.disabled) for (self.options) |item| {
                if (!item.disabled) return true;
            };
            return false;
        }
        pub fn move(self: *Self, forward: bool, wrap: bool) bool {
            if (self.disabled or self.options.len == 0) return false;
            var index = self.cursor;
            for (0..self.options.len) |_| {
                if (!wrap and ((forward and index + 1 >= self.options.len) or (!forward and index == 0))) return false;
                index = (index + (if (forward) @as(usize, 1) else self.options.len - 1)) % self.options.len;
                if (!self.options[index].disabled) {
                    self.cursor = index;
                    if (exclusive) _ = self.activate(index);
                    return true;
                }
            }
            return false;
        }
        pub fn node(self: Self) ui.AccessibleNode {
            return .{ .name = self.name, .role = .group, .disabled = self.disabled, .focused = false };
        }
        pub fn child(self: Self, i: usize, focus: bool) ui.AccessibleNode {
            const item = self.options[i];
            const off = item.disabled or self.disabled;
            return .{ .name = item.label, .role = if (exclusive) .radio else .checkbox, .disabled = off, .pressed = item.checked, .focused = !off and focus and i == self.cursor };
        }
        fn row(self: Self, r: ui.Rect, i: usize) ui.Rect {
            const n: i32 = @intCast(self.options.len);
            const top = @divFloor(r.h * @as(i32, @intCast(i)), n);
            const end = @divFloor(r.h * @as(i32, @intCast(i + 1)), n);
            return .{ .x = r.x, .y = r.y + top, .w = r.w, .h = end - top };
        }
        pub fn click(self: *Self, r: ui.Rect, x: i32, y: i32) bool {
            for (0..self.options.len) |i| if (self.row(r, i).contains(x, y)) return self.activate(i);
            return false;
        }
        pub fn hit(self: Self, r: ui.Rect, x: i32, y: i32) ?usize {
            if (self.disabled) return null;
            for (self.options, 0..) |item, i| if (!item.disabled and self.row(r, i).contains(x, y)) return i;
            return null;
        }
        pub fn draw(self: Self, c: anytype, r: ui.Rect, t: ui.Theme, focused: bool) void {
            self.drawHovered(c, r, t, focused, &.{});
        }
        pub fn drawHovered(self: Self, c: anytype, r: ui.Rect, t: ui.Theme, focused: bool, hover: []const f32) void {
            for (self.options, 0..) |item, i| {
                const box = self.row(r, i);
                const state = self.child(i, focused);
                if (!state.disabled and i < hover.len and hover[i] > 0) {
                    c.rounded(.{ .x = box.x, .y = box.y + 2, .w = box.w, .h = box.h - 4 }, 8, ui.blend(t.panel, t.raised, hover[i] * 0.65));
                }
                const size = 20;
                const mark = ui.Rect{ .x = box.x + 10, .y = box.y + @divFloor(box.h - size, 2), .w = size, .h = size };
                const radius = if (exclusive) 10 else 5;
                if (!state.disabled) c.shadow(mark, radius, 1.4, 1, t);
                if (state.focused) {
                    c.rounded(.{ .x = mark.x - 4, .y = mark.y - 4, .w = size + 8, .h = size + 8 }, radius + 4, t.ink);
                    c.rounded(.{ .x = mark.x - 2, .y = mark.y - 2, .w = size + 4, .h = size + 4 }, radius + 2, t.panel);
                }
                c.rounded(mark, radius, if (state.disabled) t.raised else if (item.checked) t.accent else t.muted);
                if (item.checked) {
                    if (exclusive) c.pill(.{ .x = mark.x + 6, .y = mark.y + 6, .w = 8, .h = 8 }, t.on_accent);
                } else c.rounded(.{ .x = mark.x + 2, .y = mark.y + 2, .w = size - 4, .h = size - 4 }, radius - 2, t.panel);
                if (!exclusive and item.stroke.value > 0) c.checkmark(mark, item.stroke.value, if (item.checked) t.on_accent else t.accent);
                c.text(mark.x + 32, mark.y, item.label, if (state.disabled) t.muted else t.ink);
            }
        }
    };
}
