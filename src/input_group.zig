const ui = @import("root.zig");

/// A labelled editor and trailing action share a surface, but retain distinct focus stops.
pub fn InputGroup(comptime capacity: usize) type {
    return struct {
        const Self = @This();
        label: ui.Label,
        editor: ui.Input(capacity),
        action: ui.Button,
        focus: enum { entry, action } = .entry,
        action_width: i32 = 72,

        pub fn init(label: [:0]const u8, initial: []const u8, action: [:0]const u8) !Self {
            return .{ .label = .{ .text = label }, .editor = try ui.Input(capacity).init(initial), .action = .{ .label = action } };
        }
        pub fn actionRect(self: *const Self, r: ui.Rect) ui.Rect {
            const w = @min(self.action_width, @divTrunc(r.w, 2));
            return .{ .x = r.x + r.w - w, .y = r.y, .w = w, .h = r.h };
        }
        pub fn editRect(self: *const Self, r: ui.Rect) ui.Rect {
            var edit = r;
            edit.w -= self.actionRect(r).w;
            return edit;
        }
        pub fn traverse(self: *Self, reverse: bool) bool {
            if (self.action.disabled) return false;
            if (reverse and self.focus == .action) {
                self.focus = .entry;
                return true;
            }
            if (!reverse and self.focus == .entry) {
                self.focus = .action;
                return true;
            }
            return false;
        }
        pub fn draw(self: *const Self, c: anytype, r: ui.Rect, t: ui.Theme, focused: bool, keyboard: bool, hover: f32) void {
            c.rounded(r, 8, t.background);
            self.editor.drawContent(c, self.editRect(r), t, focused and self.focus == .entry);
            const hit = self.actionRect(r);
            const face = ui.Rect{ .x = hit.x + 3, .y = hit.y + 3, .w = hit.w - 6, .h = hit.h - 6 };
            const action_focus = focused and self.focus == .action and keyboard;
            self.action.drawQuiet(c, face, t, if (action_focus or self.action.down) 1 else hover);
            if (action_focus) c.pill(.{ .x = face.x + 12, .y = face.y + face.h - 4, .w = face.w - 24, .h = 2 }, t.accent);
        }
    };
}
