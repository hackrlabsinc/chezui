const ui = @import("root.zig");

pub const Kbd = struct {
    keys: []const [:0]const u8,
    spoken: [:0]const u8,
    pub fn node(self: Kbd) ui.AccessibleNode {
        return .{ .name = self.spoken, .role = .label, .focused = false, .disabled = false };
    }
    pub fn draw(self: Kbd, c: anytype, r: ui.Rect, t: ui.Theme) void {
        var x = r.x;
        for (self.keys) |key| {
            const w = @max(30, c.measure(key) + 18);
            const cap = ui.Rect{ .x = x, .y = r.y, .w = w, .h = r.h };
            ui.raisedFace(c, cap, 5, t.raised, t, 1.5);
            c.center(cap, key, t.ink);
            x += w + 5;
        }
    }

    /// Width of the flat caps that `drawInline` paints.
    pub fn inlineWidth(self: Kbd, c: anytype) i32 {
        var width: i32 = 0;
        for (self.keys, 0..) |key, i| {
            if (i > 0) width += inline_gap;
            width += inlineCapWidth(c, key);
        }
        return width;
    }

    /// Flat caps tinted toward `ink`, for a shortcut shown inside another control such as a button.
    pub fn drawInline(self: Kbd, c: anytype, x: i32, center_y: i32, face: u24, ink: u24) void {
        const h = 22;
        var left = x;
        for (self.keys) |key| {
            const cap = ui.Rect{ .x = left, .y = center_y - h / 2, .w = inlineCapWidth(c, key), .h = h };
            c.rounded(cap, 5, ui.blend(face, ink, 0.16));
            c.center(cap, key, ink);
            left += cap.w + inline_gap;
        }
    }

    const inline_gap = 4;

    fn inlineCapWidth(c: anytype, key: [:0]const u8) i32 {
        return @max(22, c.measure(key) + 12);
    }
};
test "inline caps are at least square and spaced apart" {
    const Measure = struct {
        // Every byte is four units wide.
        pub fn measure(_: @This(), text: []const u8) i32 {
            return @intCast(text.len * 4);
        }
    };
    const kbd = Kbd{ .keys = &.{ "Ctrl", "N" }, .spoken = "Control plus N" };
    // "Ctrl" is 16 + 12 padding; "N" is held at the 22 minimum.
    try @import("std").testing.expectEqual(@as(i32, 28 + 4 + 22), kbd.inlineWidth(Measure{}));
}

pub const Separator = struct {
    vertical: bool = false,
    pub fn draw(self: Separator, c: anytype, r: ui.Rect, t: ui.Theme) void {
        var line = r;
        if (self.vertical) line.w = 1 else line.h = 1;
        c.rounded(line, 0, ui.blend(t.panel, t.muted, 0.38));
    }
};
pub const Avatar = struct {
    name: [:0]const u8,
    initials: [:0]const u8,
    pub fn node(self: Avatar) ui.AccessibleNode {
        return .{ .name = self.name, .role = .image, .focused = false, .disabled = false };
    }
    pub fn draw(self: Avatar, c: anytype, r: ui.Rect, t: ui.Theme) void {
        c.pill(r, ui.blend(t.panel, t.accent, 0.34));
        c.center(r, self.initials, t.ink);
    }
};
pub const Alert = struct {
    title: [:0]const u8,
    description: [:0]const u8,
    pub fn node(self: Alert) ui.AccessibleNode {
        return .{ .name = self.title, .role = .notification, .focused = false, .disabled = false };
    }
    pub fn draw(self: Alert, c: anytype, r: ui.Rect, t: ui.Theme) void {
        c.rounded(r, 8, ui.blend(t.panel, t.error_ink, 0.08));
        c.pill(.{ .x = r.x + 12, .y = r.y + 14, .w = 23, .h = 23 }, ui.blend(t.panel, t.error_ink, 0.2));
        c.center(.{ .x = r.x + 12, .y = r.y + 14, .w = 23, .h = 23 }, "!", t.error_ink);
        c.text(r.x + 46, r.y + 12, self.title, t.ink);
        c.text(r.x + 46, r.y + 40, self.description, t.muted);
    }
};
