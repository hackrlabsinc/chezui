const std = @import("std");
const ui = @import("root.zig");

pub const Label = struct {
    text: [:0]const u8,
    pub fn node(self: Label) ui.AccessibleNode {
        return .{ .name = self.text, .role = .label, .focused = false, .disabled = false };
    }
    pub fn draw(self: Label, c: anytype, r: ui.Rect, t: ui.Theme) void {
        c.text(r.x, r.y, self.text, t.ink);
    }
};

/// Capacity is in UTF-8 bytes; edits never split a scalar or partially insert a commit.
pub fn Input(comptime capacity: usize) type {
    return TextField(capacity, false);
}
pub fn Textarea(comptime capacity: usize) type {
    return TextField(capacity, true);
}
fn TextField(comptime capacity: usize, comptime multiline: bool) type {
    return struct {
        const Self = @This();
        storage: [capacity + 1]u8 = @splat(0),
        len: usize = 0,
        caret: usize = 0,
        preferred_x: ?i32 = null,
        pub fn init(initial: []const u8) !Self {
            var self = Self{};
            try self.insert(initial);
            return self;
        }
        pub fn value(self: *const Self) [:0]const u8 {
            return self.storage[0..self.len :0];
        }
        pub fn offset(self: *const Self) usize {
            return std.unicode.utf8CountCodepoints(self.storage[0..self.caret]) catch unreachable;
        }
        pub fn insert(self: *Self, bytes: []const u8) !void {
            if (!std.unicode.utf8ValidateSlice(bytes)) return error.InvalidUtf8;
            for (bytes) |b| if ((b < 32 and !(multiline and b == '\n')) or b == 127) return error.ControlCharacter;
            if (bytes.len > capacity - self.len) return error.Full;
            @memmove(self.storage[self.caret + bytes.len .. self.len + bytes.len + 1], self.storage[self.caret .. self.len + 1]);
            @memcpy(self.storage[self.caret..][0..bytes.len], bytes);
            self.caret += bytes.len;
            self.len += bytes.len;
            self.preferred_x = null;
        }
        fn next(self: *const Self, pos: usize) usize {
            if (pos == self.len) return pos;
            var end = pos + 1;
            while (end < self.len and self.storage[end] & 0xc0 == 0x80) end += 1;
            return end;
        }
        fn prev(self: *const Self, pos: usize) usize {
            if (pos == 0) return 0;
            var start = pos - 1;
            while (start > 0 and self.storage[start] & 0xc0 == 0x80) start -= 1;
            return start;
        }
        pub fn move(self: *Self, right: bool) void {
            self.preferred_x = null;
            self.caret = if (right) self.next(self.caret) else self.prev(self.caret);
        }
        pub fn erase(self: *Self, backward: bool) void {
            self.preferred_x = null;
            const start = if (backward) self.prev(self.caret) else self.caret;
            const end = if (backward) self.caret else self.next(self.caret);
            @memmove(self.storage[start..][0 .. self.len - end + 1], self.storage[end .. self.len + 1]);
            self.len -= end - start;
            self.caret = start;
        }
        const Line = struct { start: usize, end: usize, next_start: ?usize };
        fn line(self: *const Self, c: anytype, start: usize, width: i32) Line {
            var end = start;
            while (end < self.len) {
                if (self.storage[end] == '\n') return .{ .start = start, .end = end, .next_start = end + 1 };
                const n = self.next(end);
                if (end > start and c.measure(self.storage[start..n]) > width) return .{ .start = start, .end = end, .next_start = end };
                end = n;
            }
            return .{ .start = start, .end = end, .next_start = null };
        }
        fn caretRow(self: *const Self, c: anytype, width: i32) usize {
            var start: usize = 0;
            var row: usize = 0;
            while (self.line(c, start, width).next_start) |n| {
                if (n > self.caret) break;
                start = n;
                row += 1;
            }
            return row;
        }
        fn rowLine(self: *const Self, c: anytype, width: i32, row: usize) Line {
            var l = self.line(c, 0, width);
            for (0..row) |_| l = self.line(c, l.next_start orelse break, width);
            return l;
        }
        fn atX(self: *const Self, c: anytype, l: Line, x: i32) usize {
            var i = l.start;
            var left: i32 = 0;
            while (i < l.end) {
                const n = self.next(i);
                const right = c.measure(self.storage[l.start..n]);
                if (x < @divTrunc(left + right, 2)) return i;
                i = n;
                left = right;
            }
            // At a soft wrap the shared boundary belongs to the following row.
            return if (l.next_start == l.end and l.end > l.start) self.prev(l.end) else l.end;
        }
        pub fn vertical(self: *Self, c: anytype, width: i32, down: bool) void {
            const row = self.caretRow(c, width);
            const current = self.rowLine(c, width, row);
            const x = self.preferred_x orelse c.measure(self.storage[current.start..self.caret]);
            self.preferred_x = x;
            const dest = if (down) self.line(c, current.next_start orelse return, width) else if (row > 0) self.rowLine(c, width, row - 1) else return;
            self.caret = self.atX(c, dest, x);
        }
        pub fn lineEdge(self: *Self, end: bool) void {
            self.preferred_x = null;
            if (end) {
                while (self.caret < self.len and self.storage[self.caret] != '\n') self.caret = self.next(self.caret);
            } else {
                while (self.caret > 0 and self.storage[self.caret - 1] != '\n') self.caret = self.prev(self.caret);
            }
        }
        const leading = 24;
        fn visibleRows(r: ui.Rect) usize {
            return @intCast(@max(1, @divTrunc(r.h - 16, leading)));
        }
        pub fn placeMultiline(self: *Self, c: anytype, r: ui.Rect, x: i32, y: i32) void {
            const width = r.w - 28;
            const rows = visibleRows(r);
            const top = (self.caretRow(c, width) + 1) -| rows;
            const local: usize = @intCast(std.math.clamp(@divFloor(y - r.y - 8, leading), 0, @as(i32, @intCast(rows - 1))));
            self.caret = self.atX(c, self.rowLine(c, width, top + local), x - r.x - 12);
            self.preferred_x = null;
        }
        fn visibleStart(self: *const Self, c: anytype, width: i32) usize {
            var i: usize = 0;
            while (i < self.caret and c.measure(self.storage[i..self.caret]) > width) i = self.next(i);
            return i;
        }
        pub fn place(self: *Self, c: anytype, r: ui.Rect, x: i32) void {
            const start = self.visibleStart(c, r.w - 28);
            var i = start;
            var last: i32 = 0;
            while (i < self.len) {
                const end = self.next(i);
                const w = c.measure(self.storage[start..end]);
                if (x - r.x - 12 < @divTrunc(last + w, 2)) break;
                last = w;
                i = end;
            }
            self.caret = i;
        }
        pub fn draw(self: *const Self, c: anytype, r: ui.Rect, t: ui.Theme, focused: bool) void {
            c.rounded(r, 8, if (focused) t.accent else t.raised);
            const inset: i32 = if (focused) 2 else 1;
            c.rounded(.{ .x = r.x + inset, .y = r.y + inset, .w = r.w - 2 * inset, .h = r.h - 2 * inset }, 8 - inset, t.background);
            if (multiline) {
                const width = r.w - 28;
                const rows = visibleRows(r);
                const caret_row = self.caretRow(c, width);
                const top = (caret_row + 1) -| rows;
                var l = self.rowLine(c, width, top);
                for (0..rows) |i| {
                    const y = r.y + 9 + @as(i32, @intCast(i)) * leading;
                    c.text(r.x + 12, y, self.storage[l.start..l.end], t.ink);
                    if (focused and top + i == caret_row) c.rounded(.{ .x = r.x + 12 + c.measure(self.storage[l.start..self.caret]), .y = y, .w = 2, .h = 20 }, 1, t.ink);
                    l = self.line(c, l.next_start orelse break, width);
                }
                return;
            }
            const start = self.visibleStart(c, r.w - 28);
            var end = self.len;
            while (end > start and c.measure(self.storage[start..end]) > r.w - 28) end = self.prev(end);
            c.text(r.x + 12, r.y + 11, self.storage[start..end], t.ink);
            if (focused) c.rounded(.{ .x = r.x + 12 + c.measure(self.storage[start..self.caret]), .y = r.y + 10, .w = 2, .h = 22 }, 1, t.ink);
        }
    };
}

test "editing preserves UTF-8 boundaries and rejects partial commits" {
    var input = try Input(9).init("A🎬B");
    input.move(false);
    input.erase(true);
    try std.testing.expectEqualStrings("AB", input.value());
    try input.insert("é");
    try std.testing.expectEqual(2, input.offset());
    try std.testing.expectError(error.Full, input.insert("abcdef"));
    input.erase(false);
    try std.testing.expectEqualStrings("Aé", input.value());
}
