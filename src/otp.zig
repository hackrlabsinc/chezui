const std = @import("std");
const ui = @import("root.zig");

/// One accessible text entry with a visual cell per digit.
pub fn OtpField(comptime digits: usize) type {
    if (digits == 0) @compileError("OTP fields need at least one digit");
    return struct {
        const Self = @This();
        editor: ui.Input(digits) = .{},
        pub fn insert(self: *Self, text: []const u8) bool {
            for (text) |byte| if (!std.ascii.isDigit(byte)) return false;
            self.editor.insert(text) catch return false;
            return true;
        }
        pub fn place(self: *Self, r: ui.Rect, x: i32) void {
            for (0..digits) |i| if ((ui.Group{}).item(r, i, digits).?.contains(x, r.y)) {
                self.editor.caret = @min(i, self.editor.len);
                return;
            };
        }
        pub fn draw(self: *const Self, c: anytype, r: ui.Rect, t: ui.Theme, focus: bool) void {
            for (0..digits) |i| {
                const box = (ui.Group{}).item(r, i, digits).?;
                const active = focus and @min(self.editor.caret, digits - 1) == i;
                if (active) c.rounded(.{ .x = box.x - 2, .y = box.y - 2, .w = box.w + 4, .h = box.h + 4 }, 8, t.accent);
                c.rounded(box, 6, t.background);
                if (i < self.editor.len) {
                    const buffer = [2:0]u8{ self.editor.storage[i], 0 };
                    c.center(box, buffer[0..1 :0], t.ink);
                } else if (active) c.center(box, "│", t.accent);
            }
        }
    };
}
