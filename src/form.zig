const ui = @import("root.zig");

/// `submit` returns borrowed field values only after every field validates.
/// Consume or copy the values before editing the form again.
pub fn Form(comptime capacity: usize, comptime count: usize) type {
    return struct {
        const Self = @This();
        name: [:0]const u8,
        fieldset: ui.Fieldset(capacity, count),
        button: ui.Button,
        button_focus: bool = false,

        pub fn node(self: *const Self) ui.AccessibleNode {
            return .{ .name = self.name, .role = .form, .focused = false, .disabled = false };
        }
        pub fn submit(self: *Self) ?[count][:0]const u8 {
            if (self.button.disabled) return null;
            var first: ?usize = null;
            var values: [count][:0]const u8 = undefined;
            for (&self.fieldset.fields, 0..) |*field, i| {
                if (!field.validate() and first == null) first = i;
                values[i] = field.editor.value();
            }
            if (first) |i| {
                self.fieldset.current = i;
                self.button_focus = false;
                return null;
            }
            return values;
        }
        pub fn enter(self: *Self, reverse: bool) void {
            self.fieldset.enter(reverse);
            self.button_focus = !self.button.disabled and (reverse or count == 0);
        }
        pub fn traverse(self: *Self, reverse: bool) bool {
            if (self.button_focus) {
                if (!reverse or count == 0) return false;
                self.button_focus = false;
                self.fieldset.enter(true);
                return true;
            }
            if (self.fieldset.traverse(reverse)) return true;
            if (reverse or self.button.disabled) return false;
            self.button_focus = true;
            return true;
        }
        pub fn buttonRect(self: *const Self, r: ui.Rect) ui.Rect {
            return .{ .x = r.x, .y = r.y + self.fieldset.height() + 16, .w = 128, .h = 38 };
        }
        pub fn height(self: *const Self) i32 {
            return self.fieldset.height() + 54;
        }
        pub fn draw(self: *const Self, c: anytype, r: ui.Rect, t: ui.Theme, focus: bool, keyboard: bool) void {
            self.fieldset.draw(c, r, t, focus and !self.button_focus, keyboard);
            self.button.draw(c, self.buttonRect(r), t, focus and self.button_focus and keyboard);
        }
    };
}
