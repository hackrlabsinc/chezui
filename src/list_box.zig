const std = @import("std");
const ui = @import("root.zig");

/// A scrollable list of selectable rows. The owner keeps the items and draws each
/// row's content inside `rowRect`; the list owns selection, keyboard behavior, and
/// accessibility, and its `VirtualList` lays out and scrolls only the rows in view.
/// Selection follows focus, as in single-select list boxes on desktops.
pub const ListBox = struct {
    name: [:0]const u8,
    selected: ?usize = null,
    list: ui.VirtualList = .{ .item_height = 52, .padding = 4 },

    /// Updates the item count, keeping the selection on an item when possible.
    pub fn setCount(self: *ListBox, items: usize) void {
        self.list.count = items;
        if (self.selected) |i| self.selected = if (items == 0) null else @min(i, items - 1);
    }

    pub fn count(self: ListBox) usize {
        return self.list.count;
    }

    pub fn rowRect(self: ListBox, r: ui.Rect, i: usize) ui.Rect {
        return self.list.itemRect(r, i);
    }

    pub fn hit(self: ListBox, r: ui.Rect, x: i32, y: i32) ?usize {
        return self.list.hit(r, x, y);
    }

    pub fn select(self: *ListBox, r: ui.Rect, i: usize) void {
        if (i >= self.list.count) return;
        self.selected = i;
        self.list.reveal(r, i);
    }

    /// Up/Down by one, Page Up/Down by a screenful, Home/End to the ends.
    pub fn key(self: *ListBox, r: ui.Rect, k: enum { up, down, page_up, page_down, home, end }) void {
        if (self.list.count == 0) return;
        const last = self.list.count - 1;
        const page: usize = @intCast(@max(1, @divTrunc(r.h, self.list.item_height) - 1));
        const current = self.selected orelse {
            self.select(r, if (k == .end) last else 0);
            return;
        };
        self.select(r, switch (k) {
            .up => current -| 1,
            .down => @min(current + 1, last),
            .page_up => current -| page,
            .page_down => @min(current + page, last),
            .home => 0,
            .end => last,
        });
    }

    pub fn wheel(self: *ListBox, r: ui.Rect, steps: f32) void {
        self.list.wheel(r, steps);
    }

    pub fn advance(self: *ListBox, r: ui.Rect, dt: u64, reduced: bool) bool {
        return self.list.advance(r, dt, reduced);
    }

    pub fn node(self: ListBox) ui.AccessibleNode {
        return .{ .name = self.name, .role = .list_box, .disabled = false, .focused = false };
    }
    pub fn child(self: ListBox, i: usize, label: [:0]const u8, focused: bool) ui.AccessibleNode {
        return .{ .name = label, .role = .option, .selected = self.selected == i, .focused = focused and self.selected == i, .disabled = false };
    }

    /// The range of rows at least partly inside `r`.
    pub fn visible(self: ListBox, r: ui.Rect) [2]usize {
        return self.list.visible(r);
    }

    /// Paints a row's background for its state. Call before drawing the row's content.
    pub fn drawRow(_: ListBox, c: anytype, row: ui.Rect, t: ui.Theme, selected: bool, focused: bool, hovered: bool) void {
        if (selected) {
            c.rounded(row, 8, t.raised);
            if (focused) c.pill(.{ .x = row.x + 4, .y = row.y + 10, .w = 3, .h = row.h - 20 }, t.ring);
        } else if (hovered) c.rounded(row, 8, ui.blend(t.panel, t.raised, 0.5));
    }

    pub fn drawScrollbar(self: ListBox, c: anytype, r: ui.Rect, t: ui.Theme) void {
        self.list.drawScrollbar(c, r, t);
    }
};

/// `text`, shortened with a trailing ellipsis to fit `width`. Never splits a UTF-8 sequence.
pub fn fitText(c: anytype, text: []const u8, width: i32, buffer: []u8) []const u8 {
    if (c.measure(text) <= width) return text;
    const ellipsis = "…";
    var end = @min(text.len - 1, buffer.len - ellipsis.len);
    while (end > 0) {
        while (end > 0 and text[end] & 0xc0 == 0x80) end -= 1;
        @memcpy(buffer[0..end], text[0..end]);
        @memcpy(buffer[end..][0..ellipsis.len], ellipsis);
        if (c.measure(buffer[0 .. end + ellipsis.len]) <= width) return buffer[0 .. end + ellipsis.len];
        end -= 1;
    }
    return ellipsis;
}

/// Label and value pairs, such as a clip's properties in an inspector.
pub const PropertyList = struct {
    pub const Entry = struct { label: [:0]const u8, value: [:0]const u8 };
    entries: []const Entry,
    row_height: i32 = 30,

    pub fn height(self: PropertyList) i32 {
        return @as(i32, @intCast(self.entries.len)) * self.row_height;
    }

    /// Labels sit in a muted left column and values in the remaining width, with a
    /// faint divider between rows.
    pub fn draw(self: PropertyList, c: anytype, r: ui.Rect, t: ui.Theme) void {
        const label_w = @min(120, @divTrunc(r.w * 2, 5));
        for (self.entries, 0..) |entry, i| {
            const y = r.y + @as(i32, @intCast(i)) * self.row_height;
            if (y + self.row_height > r.y + r.h) break;
            if (i > 0) c.fill(.{ .x = r.x, .y = y, .w = r.w, .h = 1 }, ui.blend(t.panel, t.ink, 0.07));
            c.text(r.x, y + @divTrunc(self.row_height, 2) - 10, entry.label, t.muted);
            var buffer: [256]u8 = undefined;
            c.text(r.x + label_w, y + @divTrunc(self.row_height, 2) - 10, fitText(c, entry.value, r.w - label_w, &buffer), t.ink);
        }
    }

    /// Each entry is announced as "Label: value".
    pub fn entryName(entry: Entry, buffer: []u8) [:0]const u8 {
        return std.fmt.bufPrintSentinel(buffer, "{s}: {s}", .{ entry.label, entry.value }, 0) catch entry.label;
    }
};

test "keys move the selection and scrolling keeps it visible" {
    const r = ui.Rect{ .x = 0, .y = 0, .w = 200, .h = 160 };
    var list = ListBox{ .name = "Clips", .list = .{ .item_height = 40, .padding = 4 } };
    list.setCount(10);
    list.key(r, .down);
    try std.testing.expectEqual(@as(?usize, 0), list.selected);
    list.key(r, .end);
    try std.testing.expectEqual(@as(?usize, 9), list.selected);
    try std.testing.expectEqual(@as(f32, 248), list.list.target);
    list.key(r, .page_up);
    try std.testing.expectEqual(@as(?usize, 6), list.selected);
    list.key(r, .home);
    try std.testing.expect(list.selected == 0 and list.list.target == 0);
    list.setCount(0);
    try std.testing.expect(list.selected == null);
}

test "hits account for scrolling and wheels clamp to the content" {
    const r = ui.Rect{ .x = 0, .y = 0, .w = 200, .h = 100 };
    var list = ListBox{ .name = "Clips", .list = .{ .item_height = 40, .padding = 4 } };
    list.setCount(5);
    try std.testing.expectEqual(@as(?usize, 1), list.hit(r, 10, 50));
    list.wheel(r, -100);
    while (list.advance(r, 16, false)) {}
    try std.testing.expectEqual(@as(f32, 108), list.list.scroll.value);
    try std.testing.expectEqual(@as(?usize, 4), list.hit(r, 10, 90));
    try std.testing.expect(list.hit(r, 10, 200) == null);
}

test "fitted text ends in an ellipsis without splitting characters" {
    const Measure = struct {
        // Every byte is one unit wide.
        fn measure(_: @This(), text: []const u8) i32 {
            return @intCast(text.len);
        }
    };
    var buffer: [64]u8 = undefined;
    try std.testing.expectEqualStrings("short", fitText(Measure{}, "short", 10, &buffer));
    try std.testing.expectEqualStrings("/tmp/op…", fitText(Measure{}, "/tmp/opencode/clips", 10, &buffer));
    try std.testing.expectEqualStrings("ab…", fitText(Measure{}, "ab×cd", 5, &buffer));
}
