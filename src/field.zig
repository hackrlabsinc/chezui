const std = @import("std");
const ui = @import("root.zig");

/// Validation starts on blur or submission; subsequent edits update the error.
pub fn Field(comptime capacity: usize) type {
    return struct {
        const Self = @This();
        label: ui.Label,
        editor: ui.Input(capacity) = .{},
        hint: [:0]const u8 = "",
        required: bool = false,
        missing: [:0]const u8 = "Enter a value.",
        validator: ?*const fn ([]const u8) ?[:0]const u8 = null,
        validated: bool = false,

        pub fn problem(self: *const Self) ?[:0]const u8 {
            if (!self.validated) return null;
            const value = self.editor.value();
            if (self.required and std.mem.trim(u8, value, " \t\r\n").len == 0) return self.missing;
            if (self.validator) |check| return check(value);
            return null;
        }
        pub fn validate(self: *Self) bool {
            self.validated = true;
            return self.problem() == null;
        }
        pub fn description(self: *const Self) [:0]const u8 {
            return self.problem() orelse self.hint;
        }
        pub fn node(self: *const Self, focus: bool) ui.AccessibleNode {
            return .{ .name = self.label.text, .role = .entry, .focused = focus, .disabled = false, .required = self.required, .invalid = self.problem() != null };
        }
        pub fn draw(self: *const Self, c: anytype, label_bounds: ui.Rect, input_bounds: ui.Rect, t: ui.Theme, focus: bool, keyboard: bool) void {
            self.label.draw(c, label_bounds, t);
            if (self.required) c.text(label_bounds.x + c.measure(self.label.text) + 10, label_bounds.y, "Required", t.muted);
            if (focus and keyboard) c.rounded(.{ .x = input_bounds.x - 2, .y = input_bounds.y - 2, .w = input_bounds.w + 4, .h = input_bounds.h + 4 }, 10, t.accent);
            self.editor.draw(c, input_bounds, t, focus);
            c.text(input_bounds.x, input_bounds.y + input_bounds.h + 12, self.description(), if (self.problem() != null) t.error_ink else t.muted);
        }
    };
}

test "required field validates on demand and clears its error on correction" {
    var field = Field(40){ .label = .{ .text = "Name" }, .required = true, .hint = "Display name" };
    try std.testing.expect(!field.node(false).invalid);
    try field.editor.insert("  ");
    try std.testing.expect(!field.validate());
    try std.testing.expectEqualStrings("Enter a value.", field.description());
    try field.editor.insert("A");
    try std.testing.expectEqualStrings("Display name", field.description());
}
