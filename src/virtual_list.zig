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
    }

    /// Eases the scroll toward its target. Returns whether it's still moving.
    pub fn advance(self: *VirtualList, r: ui.Rect, dt: u64, reduced: bool) bool {
        self.target = std.math.clamp(self.target, 0, self.maxScroll(r));
        return self.scroll.advance(self.target, dt, ui.duration.popup, reduced);
    }

    /// Jumps to the top, such as after the items change.
    pub fn reset(self: *VirtualList) void {
        self.target = 0;
        self.scroll = .{};
    }

    /// A thin scrollbar at the right edge, shown only when the content overflows.
    pub fn drawScrollbar(self: VirtualList, c: anytype, r: ui.Rect, t: ui.Theme) void {
        (ScrollIndicator{ .content = self.contentHeight(r.w), .offset = self.scroll.value }).draw(c, r, t);
    }
};

/// A thin bar at the right of a view scrolled by pixels, showing how much of
/// its content is in view and where. It shows only when the content overflows.
pub const ScrollIndicator = struct {
    /// The height of everything the view scrolls through.
    content: i32,
    /// How far the view is scrolled down, in pixels.
    offset: f32,

    pub fn thumb(self: ScrollIndicator, r: ui.Rect) ?ui.Rect {
        if (self.content <= r.h) return null;
        const h = @max(24, @divTrunc(r.h * r.h, self.content));
        const travel: f32 = @floatFromInt(r.h - h);
        const fraction = std.math.clamp(self.offset / @as(f32, @floatFromInt(self.content - r.h)), 0, 1);
        return .{ .x = r.x + r.w - 6, .y = r.y + @as(i32, @intFromFloat(@round(fraction * travel))), .w = 4, .h = h };
    }

    pub fn draw(self: ScrollIndicator, c: anytype, r: ui.Rect, t: ui.Theme) void {
        if (self.thumb(r)) |bar| c.pill(bar, ui.blend(t.panel, t.muted, 0.5));
    }
};

test "a scroll indicator shows only when content overflows, and spans the view at the ends" {
    const r = ui.Rect{ .x = 0, .y = 100, .w = 300, .h = 200 };
    try std.testing.expectEqual(@as(?ui.Rect, null), (ScrollIndicator{ .content = 200, .offset = 0 }).thumb(r));
    const top = (ScrollIndicator{ .content = 400, .offset = 0 }).thumb(r).?;
    try std.testing.expectEqual(@as(i32, 100), top.y);
    try std.testing.expectEqual(@as(i32, 100), top.h);
    const bottom = (ScrollIndicator{ .content = 400, .offset = 200 }).thumb(r).?;
    try std.testing.expectEqual(r.y + r.h, bottom.y + bottom.h);
    // A little overflow still gets a bar long enough to see.
    try std.testing.expect((ScrollIndicator{ .content = 10_000, .offset = 0 }).thumb(r).?.h >= 24);
}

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
