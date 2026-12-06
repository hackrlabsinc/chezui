const std = @import("std");
const ui = @import("root.zig");

/// A scrolling list, or grid, that only ever touches the items in view: their
/// range and rectangles come straight from the scroll position, so a list of a
/// million items costs the same per frame as a list of ten. The owner keeps the
/// items and draws each visible one in `itemRect`.
pub const VirtualList = struct {
    count: usize = 0,
    item_height: i32,
    /// Items at least this wide wrap into as many columns as fit; 0 keeps one column.
    min_item_width: i32 = 0,
    /// Space around the items, inside the list's rectangle.
    padding: i32 = 0,
    /// Scroll position in pixels, eased toward `target`.
    scroll: ui.Transition = .{},
    target: f32 = 0,
    bar: ui.Scrollbar = .{},

    pub fn columns(self: VirtualList, width: i32) usize {
        if (self.min_item_width <= 0) return 1;
        return @intCast(@max(1, @divTrunc(width - 2 * self.padding, self.min_item_width)));
    }

    fn rows(self: VirtualList, width: i32) usize {
        const n = self.columns(width);
        return (self.count + n - 1) / n;
    }

    /// The height of every item together, with padding.
    pub fn contentHeight(self: VirtualList, width: i32) i32 {
        return @as(i32, @intCast(self.rows(width))) * self.item_height + 2 * self.padding;
    }

    fn maxScroll(self: VirtualList, r: ui.Rect) f32 {
        return @floatFromInt(@max(0, self.contentHeight(r.w) - r.h));
    }

    fn offset(self: VirtualList) i32 {
        return @intFromFloat(@round(self.scroll.value));
    }

    pub fn itemRect(self: VirtualList, r: ui.Rect, i: usize) ui.Rect {
        const n = self.columns(r.w);
        const width = @divTrunc(r.w - 2 * self.padding, @as(i32, @intCast(n)));
        const column: i32 = @intCast(i % n);
        const row: i32 = @intCast(i / n);
        return .{
            .x = r.x + self.padding + column * width,
            .y = r.y + self.padding + row * self.item_height - self.offset(),
            .w = width,
            .h = self.item_height,
        };
    }

    /// The range of items at least partly inside `r`.
    pub fn visible(self: VirtualList, r: ui.Rect) [2]usize {
        const n = self.columns(r.w);
        const top = @max(0, self.offset() - self.padding);
        const first_row: usize = @intCast(@divTrunc(top, self.item_height));
        const last_row: usize = @intCast(@divTrunc(top + r.h, self.item_height) + 1);
        return .{ @min(first_row * n, self.count), @min(last_row * n, self.count) };
    }

    pub fn hit(self: VirtualList, r: ui.Rect, x: i32, y: i32) ?usize {
        if (!r.contains(x, y)) return null;
        const row_offset = y - r.y - self.padding + self.offset();
        const column_offset = x - r.x - self.padding;
        if (row_offset < 0 or column_offset < 0) return null;
        const n = self.columns(r.w);
        const width = @divTrunc(r.w - 2 * self.padding, @as(i32, @intCast(n)));
        const column: usize = @intCast(@divTrunc(column_offset, width));
        if (column >= n) return null;
        const i = @as(usize, @intCast(@divTrunc(row_offset, self.item_height))) * n + column;
        return if (i < self.count) i else null;
    }

    /// Scrolls just enough to show item `i` in full.
    pub fn reveal(self: *VirtualList, r: ui.Rect, i: usize) void {
        const row: i32 = @intCast(i / self.columns(r.w));
        const top: f32 = @floatFromInt(row * self.item_height);
        const bottom = top + @as(f32, @floatFromInt(self.item_height + 2 * self.padding));
        if (top < self.target) self.target = top;
        if (bottom > self.target + @as(f32, @floatFromInt(r.h))) self.target = bottom - @as(f32, @floatFromInt(r.h));
        self.target = std.math.clamp(self.target, 0, self.maxScroll(r));
    }

    /// Wheel steps scroll by half an item each.
    pub fn wheel(self: *VirtualList, r: ui.Rect, steps: f32) void {
        self.target = std.math.clamp(self.target - steps * @as(f32, @floatFromInt(self.item_height)) / 2, 0, self.maxScroll(r));
        self.bar.show();
    }

    /// Eases the scroll toward its target, and the scrollbar's animations.
    /// Returns whether either is still moving.
    pub fn advance(self: *VirtualList, r: ui.Rect, dt: u64, reduced: bool) bool {
        self.target = std.math.clamp(self.target, 0, self.maxScroll(r));
        const scrolling = self.scroll.advance(self.target, dt, ui.duration.popup, reduced);
        return self.bar.advance(dt, reduced) or scrolling;
    }

    /// Jumps to the top, such as after the items change.
    pub fn reset(self: *VirtualList) void {
        self.target = 0;
        self.scroll = .{};
        self.bar.show();
    }

    /// What the scrollbar scrolls, for its geometry.
    pub fn barView(self: VirtualList, r: ui.Rect) ui.Scrollbar.View {
        return .{ .r = r, .content = self.contentHeight(r.w), .offset = self.scroll.value };
    }

    /// The pointer moved; returns whether the scrollbar changed.
    pub fn pointBar(self: *VirtualList, r: ui.Rect, x: i32, y: i32) bool {
        return self.bar.point(self.barView(r), x, y);
    }

    /// A press on the scrollbar picks it up and scrolls there at once.
    /// Returns false when the press isn't on the bar.
    pub fn beginBar(self: *VirtualList, r: ui.Rect, x: i32, y: i32) bool {
        const to = self.bar.begin(self.barView(r), x, y) orelse return false;
        self.jump(to);
        return true;
    }

    pub fn dragBar(self: *VirtualList, r: ui.Rect, y: i32) void {
        if (self.bar.drag(self.barView(r), y)) |to| self.jump(to);
    }

    /// Dragging follows the pointer exactly, without easing.
    fn jump(self: *VirtualList, to: f32) void {
        self.target = to;
        self.scroll.set(to);
    }

    pub fn drawScrollbar(self: VirtualList, c: anytype, r: ui.Rect, t: ui.Theme) void {
        self.bar.draw(c, self.barView(r), t);
    }
};

test "a grid lays out only the rows in view" {
    const r = ui.Rect{ .x = 10, .y = 20, .w = 400, .h = 200 };
    var grid = VirtualList{ .count = 1000, .item_height = 50, .min_item_width = 100 };
    try std.testing.expectEqual(@as(usize, 4), grid.columns(r.w));
    try std.testing.expectEqual(@as(i32, 250 * 50), grid.contentHeight(r.w));
    // Four rows fit, and a fifth peeks in.
    try std.testing.expectEqual([2]usize{ 0, 20 }, grid.visible(r));
    try std.testing.expectEqual(ui.Rect{ .x = 110, .y = 70, .w = 100, .h = 50 }, grid.itemRect(r, 5));
    try std.testing.expectEqual(@as(?usize, 5), grid.hit(r, 150, 90));

    grid.target = 1000;
    _ = grid.advance(r, 0, true);
    try std.testing.expectEqual([2]usize{ 80, 100 }, grid.visible(r));
    try std.testing.expectEqual(@as(?usize, 81), grid.hit(r, 150, 30));
    grid.reveal(r, 0);
    try std.testing.expectEqual(@as(f32, 0), grid.target);
    grid.wheel(r, -1_000_000);
    try std.testing.expectEqual(@as(f32, 250 * 50 - 200), grid.target);
}

test "the last row can be partial, and points past it hit nothing" {
    const r = ui.Rect{ .x = 0, .y = 0, .w = 300, .h = 300 };
    const grid = VirtualList{ .count = 7, .item_height = 50, .min_item_width = 100 };
    try std.testing.expectEqual([2]usize{ 0, 7 }, grid.visible(r));
    try std.testing.expectEqual(@as(?usize, 6), grid.hit(r, 10, 110));
    try std.testing.expect(grid.hit(r, 150, 110) == null);
    try std.testing.expect(grid.hit(r, 10, 160) == null);
}
