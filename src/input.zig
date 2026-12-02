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
/// Selections dim when their field loses focus, as on desktop platforms.
fn selectionColor(t: ui.Theme, focused: bool) u24 {
    return ui.blend(t.background, t.ink, if (focused) 0.24 else 0.12);
}

fn TextField(comptime capacity: usize, comptime multiline: bool) type {
    return struct {
        const Self = @This();
        storage: [capacity + 1]u8 = @splat(0),
        len: usize = 0,
        caret: usize = 0,
        /// The fixed end of the selection; the caret is the moving end.
        anchor: ?usize = null,
        preferred_x: ?i32 = null,
        /// Increments whenever the text changes, so owners can refresh derived state.
        revision: u32 = 0,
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
        /// The selected byte range, ordered, or null when nothing is selected.
        pub fn selection(self: *const Self) ?[2]usize {
            const a = self.anchor orelse return null;
            if (a == self.caret) return null;
            return .{ @min(a, self.caret), @max(a, self.caret) };
        }
        pub fn selectedText(self: *const Self) []const u8 {
            const r = self.selection() orelse return "";
            return self.storage[r[0]..r[1]];
        }
        /// Removes the selection. Returns false when nothing was selected.
        pub fn deleteSelection(self: *Self) bool {
            const r = self.selection() orelse return false;
            @memmove(self.storage[r[0]..][0 .. self.len - r[1] + 1], self.storage[r[1] .. self.len + 1]);
            self.len -= r[1] - r[0];
            self.caret = r[0];
            self.anchor = null;
            self.preferred_x = null;
            self.revision +%= 1;
            return true;
        }
        /// Shift-style movement keeps the anchor; plain movement drops it.
        fn extendFrom(self: *Self, extend: bool) void {
            if (extend) {
                if (self.anchor == null) self.anchor = self.caret;
            } else self.anchor = null;
        }
        /// Replaces the selection, if any. Rejects the whole insertion rather than truncating it.
        pub fn insert(self: *Self, bytes: []const u8) !void {
            if (!std.unicode.utf8ValidateSlice(bytes)) return error.InvalidUtf8;
            for (bytes) |b| if ((b < 32 and !(multiline and b == '\n')) or b == 127) return error.ControlCharacter;
            const replaced = if (self.selection()) |r| r[1] - r[0] else 0;
            if (bytes.len > capacity - (self.len - replaced)) return error.Full;
            _ = self.deleteSelection();
            self.anchor = null;
            self.revision +%= 1;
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
        /// Moves by one character, collapsing any selection to its matching edge.
        pub fn move(self: *Self, right: bool) void {
            self.step(right, false, false);
        }
        /// Moves by a character or, with `word`, to the next word boundary. `extend` grows the selection.
        pub fn step(self: *Self, right: bool, extend: bool, word: bool) void {
            self.preferred_x = null;
            if (!extend) if (self.selection()) |r| {
                self.anchor = null;
                self.caret = if (right) r[1] else r[0];
                if (!word) return;
            };
            self.extendFrom(extend);
            self.caret = if (word) self.wordEdge(self.caret, right) else if (right) self.next(self.caret) else self.prev(self.caret);
        }
        fn isWord(self: *const Self, pos: usize) bool {
            const b = self.storage[pos];
            return std.ascii.isAlphanumeric(b) or b == '_' or b >= 0x80;
        }
        /// The next word boundary: skip separators, then the word, as desktop editors do.
        fn wordEdge(self: *const Self, from: usize, right: bool) usize {
            var pos = from;
            if (right) {
                while (pos < self.len and !self.isWord(pos)) pos = self.next(pos);
                while (pos < self.len and self.isWord(pos)) pos = self.next(pos);
            } else {
                while (pos > 0 and !self.isWord(self.prev(pos))) pos = self.prev(pos);
                while (pos > 0 and self.isWord(self.prev(pos))) pos = self.prev(pos);
            }
            return pos;
        }
        pub fn selectAll(self: *Self) void {
            self.anchor = 0;
            self.caret = self.len;
            self.preferred_x = null;
        }
        /// Selects the word, or run of separators, around the caret.
        pub fn selectWord(self: *Self) void {
            const on_word = (self.caret < self.len and self.isWord(self.caret)) or (self.caret > 0 and self.isWord(self.prev(self.caret)));
            var start = self.caret;
            var end = self.caret;
            while (start > 0 and self.isWord(self.prev(start)) == on_word and self.storage[self.prev(start)] != '\n') start = self.prev(start);
            while (end < self.len and self.isWord(end) == on_word and self.storage[end] != '\n') end = self.next(end);
            self.anchor = start;
            self.caret = end;
            self.preferred_x = null;
        }
        /// Selects the caret's line; a single-line field selects everything.
        pub fn selectLine(self: *Self) void {
            var start = self.caret;
            var end = self.caret;
            while (start > 0 and self.storage[start - 1] != '\n') start -= 1;
            while (end < self.len and self.storage[end] != '\n') end += 1;
            self.anchor = start;
            self.caret = end;
            self.preferred_x = null;
        }
        /// Deletes back or forward to a word boundary, or the selection if there is one.
        pub fn eraseWord(self: *Self, backward: bool) void {
            if (self.deleteSelection()) return;
            self.anchor = self.caret;
            self.caret = self.wordEdge(self.caret, !backward);
            _ = self.deleteSelection();
            self.anchor = null;
        }
        pub fn erase(self: *Self, backward: bool) void {
            if (self.deleteSelection()) return;
            self.anchor = null;
            self.revision +%= 1;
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
        pub fn vertical(self: *Self, c: anytype, width: i32, down: bool, extend: bool) void {
            self.extendFrom(extend);
            const row = self.caretRow(c, width);
            const current = self.rowLine(c, width, row);
            const x = self.preferred_x orelse c.measure(self.storage[current.start..self.caret]);
            self.preferred_x = x;
            const dest = if (down) self.line(c, current.next_start orelse return, width) else if (row > 0) self.rowLine(c, width, row - 1) else return;
            self.caret = self.atX(c, dest, x);
        }
        pub fn lineEdge(self: *Self, end: bool) void {
            self.edge(end, false, false);
        }
        /// Home and End: the line edge, or with `document` the start or end of all text.
        pub fn edge(self: *Self, end: bool, extend: bool, document: bool) void {
            self.extendFrom(extend);
            self.preferred_x = null;
            if (document) {
                self.caret = if (end) self.len else 0;
                return;
            }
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
        /// Places the caret under a pointer. A fresh press anchors a selection that dragging
        /// then extends; `extend` grows the current selection, as Shift+click does.
        pub fn placeMultiline(self: *Self, c: anytype, r: ui.Rect, x: i32, y: i32, extend: bool) void {
            if (extend and self.anchor == null) self.anchor = self.caret;
            defer if (!extend) {
                self.anchor = self.caret;
            };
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
        pub fn place(self: *Self, c: anytype, r: ui.Rect, x: i32, extend: bool) void {
            if (extend and self.anchor == null) self.anchor = self.caret;
            defer if (!extend) {
                self.anchor = self.caret;
            };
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
            c.rounded(r, 8, t.background);
            self.drawContent(c, r, t, focused);
        }
        pub fn drawContent(self: *const Self, c: anytype, r: ui.Rect, t: ui.Theme, focused: bool) void {
            if (multiline) {
                const width = r.w - 28;
                const rows = visibleRows(r);
                const caret_row = self.caretRow(c, width);
                const top = (caret_row + 1) -| rows;
                var l = self.rowLine(c, width, top);
                for (0..rows) |i| {
                    const y = r.y + 9 + @as(i32, @intCast(i)) * leading;
                    if (self.selection()) |sel| {
                        const a = @max(sel[0], l.start);
                        const b = @min(sel[1], l.end);
                        // A selected line break shows as a short tail past the text.
                        const tail: i32 = if (sel[0] <= l.end and sel[1] > l.end) 6 else 0;
                        if (b > a or tail > 0) {
                            const x0 = c.measure(self.storage[l.start..@min(a, l.end)]);
                            const x1 = c.measure(self.storage[l.start..@max(a, b)]) + tail;
                            c.rounded(.{ .x = r.x + 12 + x0, .y = y - 1, .w = x1 - x0, .h = 22 }, 3, selectionColor(t, focused));
                        }
                    }
                    c.text(r.x + 12, y, self.storage[l.start..l.end], t.ink);
                    if (focused and self.selection() == null and top + i == caret_row) c.rounded(.{ .x = r.x + 12 + c.measure(self.storage[l.start..self.caret]), .y = y, .w = 2, .h = 20 }, 1, t.ink);
                    l = self.line(c, l.next_start orelse break, width);
                }
                return;
            }
            // Text, caret and selection center on the field, whatever its height.
            const mid = r.y + @divTrunc(r.h, 2);
            const start = self.visibleStart(c, r.w - 28);
            var end = self.len;
            while (end > start and c.measure(self.storage[start..end]) > r.w - 28) end = self.prev(end);
            if (self.selection()) |sel| {
                const a = std.math.clamp(sel[0], start, end);
                const b = std.math.clamp(sel[1], start, end);
                if (b > a) {
                    const x0 = c.measure(self.storage[start..a]);
                    const x1 = c.measure(self.storage[start..b]);
                    c.rounded(.{ .x = r.x + 12 + x0, .y = mid - 12, .w = x1 - x0, .h = 24 }, 3, selectionColor(t, focused));
                }
            }
            c.text(r.x + 12, mid - 10, self.storage[start..end], t.ink);
            if (focused and self.selection() == null) c.rounded(.{ .x = r.x + 12 + c.measure(self.storage[start..self.caret]), .y = mid - 11, .w = 2, .h = 22 }, 1, t.ink);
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

test "selection replaces on insert and collapses on plain movement" {
    var input = try Input(32).init("rough cut one");
    input.edge(false, false, true);
    input.step(true, true, true);
    try std.testing.expectEqualStrings("rough", input.selectedText());
    try input.insert("final");
    try std.testing.expectEqualStrings("final cut one", input.value());
    input.step(true, true, true);
    input.step(true, true, true);
    try std.testing.expectEqualStrings(" cut one", input.selectedText());
    input.move(false);
    try std.testing.expect(input.selection() == null and input.caret == 5);
    input.selectAll();
    input.erase(true);
    try std.testing.expectEqualStrings("", input.value());
}

test "word erase, double-click words and triple-click lines" {
    var notes = try Textarea(64).init("Hold the wide shot.\nCut to the interview.");
    notes.caret = 3;
    notes.selectWord();
    try std.testing.expectEqualStrings("Hold", notes.selectedText());
    notes.caret = 24;
    notes.anchor = null;
    notes.selectLine();
    try std.testing.expectEqualStrings("Cut to the interview.", notes.selectedText());
    notes.edge(true, false, true);
    notes.eraseWord(true);
    try std.testing.expectEqualStrings("Hold the wide shot.\nCut to the ", notes.value());
    var full = try Input(4).init("abcd");
    full.selectAll();
    try full.insert("xy");
    try std.testing.expectEqualStrings("xy", full.value());
}
