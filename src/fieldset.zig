const ui = @import("root.zig");

/// Children retain their own label, value and validation. Order is both visual and keyboard order.
pub fn Fieldset(comptime capacity: usize, comptime count: usize) type {
    return struct {
        const Self = @This();
        legend: ui.Label,
        fields: [count]ui.Field(capacity),
        current: usize = 0,
        pub fn node(self: *const Self) ui.AccessibleNode {
            return .{ .name = self.legend.text, .role = .group, .focused = false, .disabled = false };
        }
        pub fn enter(self: *Self, backward: bool) void {
            if (count > 0) self.current = if (backward) count - 1 else 0;
        }
        pub fn traverse(self: *Self, backward: bool) bool {
            if (count == 0) return false;
            _ = self.fields[self.current].validate();
            if (backward) {
                if (self.current == 0) return false;
                self.current -= 1;
            } else {
                if (self.current + 1 >= count) return false;
                self.current += 1;
            }
            return true;
        }
        pub fn labelRect(self: *const Self, r: ui.Rect, i: usize) ui.Rect {
            var y = r.y + 42;
            for (self.fields[0..i]) |*field| y += if (field.description().len != 0) @as(i32, 112) else 88;
            return .{ .x = r.x, .y = y, .w = r.w, .h = 22 };
        }
        pub fn editRect(self: *const Self, r: ui.Rect, i: usize) ui.Rect {
            var box = self.labelRect(r, i);
            box.y += 28;
            box.h = 42;
            return box;
        }
        pub fn height(self: *const Self) i32 {
            if (count == 0) return 22;
            const last = self.editRect(.{ .x = 0, .y = 0, .w = 0, .h = 0 }, count - 1);
            return last.y + last.h + if (self.fields[count - 1].description().len != 0) @as(i32, 32) else 0;
        }
        pub fn hit(self: *const Self, r: ui.Rect, x: i32, y: i32) ?usize {
            for (0..count) |i| if (self.labelRect(r, i).contains(x, y) or self.editRect(r, i).contains(x, y)) return i;
            return null;
        }
        pub fn draw(self: *const Self, c: anytype, r: ui.Rect, t: ui.Theme, focused: bool, keyboard: bool) void {
            self.legend.draw(c, r, t);
            for (&self.fields, 0..) |*field, i| field.draw(c, self.labelRect(r, i), self.editRect(r, i), t, focused and self.current == i, keyboard);
        }
    };
}
