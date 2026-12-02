const ui = @import("root.zig");

pub const Card = struct {
    title: [:0]const u8,
    pub fn draw(self: Card, c: anytype, r: ui.Rect, t: ui.Theme) ui.Rect {
        if (t.relief) c.shadow(r, 10, 3, 2, t);
        c.rounded(r, 10, t.panel);
        c.text(r.x + 16, r.y + 13, self.title, t.ink);
        return .{ .x = r.x + 16, .y = r.y + 43, .w = @max(0, r.w - 32), .h = @max(0, r.h - 55) };
    }
};
pub const Frame = struct {
    caption: [:0]const u8,
    pub fn draw(self: Frame, c: anytype, r: ui.Rect, t: ui.Theme) ui.Rect {
        c.rounded(r, 10, t.raised);
        const content = ui.Rect{ .x = r.x + 4, .y = r.y + 4, .w = @max(0, r.w - 8), .h = @max(0, r.h - 38) };
        c.rounded(content, 7, t.background);
        c.text(r.x + 12, r.y + r.h - 27, self.caption, t.ink);
        return content;
    }
};
pub const Empty = struct {
    title: [:0]const u8,
    description: [:0]const u8,
    pub fn draw(self: Empty, c: anytype, r: ui.Rect, t: ui.Theme) void {
        // Title and description stay together as one group centered in the area.
        const mid = r.y + @divTrunc(r.h, 2);
        c.center(.{ .x = r.x, .y = mid - 24, .w = r.w, .h = 22 }, self.title, t.ink);
        c.center(.{ .x = r.x, .y = mid + 2, .w = r.w, .h = 22 }, self.description, t.muted);
    }
};
pub const Group = struct {
    vertical: bool = false,
    gap: i32 = 4,
    pub fn item(self: Group, r: ui.Rect, index: usize, count: usize) ?ui.Rect {
        if (index >= count) return null;
        const n: i32 = @intCast(count);
        const i: i32 = @intCast(index);
        const length = if (self.vertical) r.h else r.w;
        const gap = if (n == 1) 0 else @min(@max(0, self.gap), @divTrunc(length, n - 1));
        const available = length - gap * (n - 1);
        const a = @divTrunc(available * i, n);
        const b = @divTrunc(available * (i + 1), n);
        var cell = r;
        if (self.vertical) {
            cell.y += a + gap * i;
            cell.h = b - a;
        } else {
            cell.x += a + gap * i;
            cell.w = b - a;
        }
        return cell;
    }
};
