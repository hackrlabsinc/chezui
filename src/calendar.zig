const ui = @import("root.zig");
const std = @import("std");

pub const Date = struct {
    year: i32,
    month: u8,
    day: u8,

    pub fn daysInMonth(self: Date) u8 {
        return switch (self.month) {
            4, 6, 9, 11 => 30,
            2 => if (@mod(self.year, 4) == 0 and (@mod(self.year, 100) != 0 or @mod(self.year, 400) == 0)) 29 else 28,
            else => 31,
        };
    }

    pub fn shiftMonth(self: *Date, delta: i32) void {
        const month = @as(i32, self.month) - 1 + delta;
        self.year += @divFloor(month, 12);
        self.month = @intCast(@mod(month, 12) + 1);
        self.day = @min(self.day, self.daysInMonth());
    }

    pub fn shift(self: *Date, delta: i32) void {
        var day = @as(i32, self.day) + delta;
        while (day < 1) {
            self.shiftMonth(-1);
            day += self.daysInMonth();
        }
        while (day > self.daysInMonth()) {
            day -= self.daysInMonth();
            self.shiftMonth(1);
        }
        self.day = @intCast(day);
    }

    /// 0 is Sunday.
    pub fn weekday(self: Date) u8 {
        const offsets = [_]i32{ 0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4 };
        const y = self.year - @as(i32, @intFromBool(self.month < 3));
        return @intCast(@mod(y + @divFloor(y, 4) - @divFloor(y, 100) + @divFloor(y, 400) + offsets[self.month - 1] + self.day, 7));
    }

    pub fn order(self: Date) i64 {
        return @as(i64, self.year) * 512 + @as(i64, self.month) * 32 + self.day;
    }

    pub fn sameMonth(self: Date, other: Date) bool {
        return self.year == other.year and self.month == other.month;
    }

    /// ISO 8601, for machines and assistive technology.
    pub fn format(self: Date, buffer: []u8) [:0]const u8 {
        return std.fmt.bufPrintSentinel(buffer, "{d}-{d:0>2}-{d:0>2}", .{ @as(u32, @intCast(self.year)), self.month, self.day }, 0) catch unreachable;
    }

    /// "November 27, 2026", for display.
    pub fn formatLong(self: Date, buffer: []u8) [:0]const u8 {
        return std.fmt.bufPrintSentinel(buffer, "{s} {d}, {d}", .{ month_names[self.month - 1], self.day, @as(u32, @intCast(self.year)) }, 0) catch unreachable;
    }
};

const month_names = [_][]const u8{ "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" };
const weekday_names = [_][:0]const u8{ "Su", "Mo", "Tu", "We", "Th", "Fr", "Sa" };

/// A month grid after Coss's calendar: 36 px cells, a centered caption between
/// previous and next buttons, and muted days from adjacent months. The cursor is
/// the keyboard-focused day, and its month is the month shown.
pub const Calendar = struct {
    cursor: Date,
    selected: ?Date = null,
    mode: enum { single, range, multiple } = .single,
    range_end: ?Date = null,
    /// Caller-owned storage, used only for multiple selection.
    dates: []Date = &.{},
    count: usize = 0,
    /// Marked with a dot under the day number.
    today: ?Date = null,
    /// 0 starts weeks on Sunday, as Coss does for en-US; 1 starts on Monday.
    week_start: u8 = 0,

    pub const cell = 36;
    const caption_gap = 4;

    pub const Key = enum { left, right, up, down, page_up, page_down, home, end };

    pub fn contains(self: Calendar, date: Date) bool {
        if (self.mode == .multiple) {
            for (self.dates[0..self.count]) |d| if (std.meta.eql(d, date)) return true;
            return false;
        }
        const from = self.selected orelse return false;
        const to = if (self.mode == .range) self.range_end orelse from else from;
        return date.order() >= @min(from.order(), to.order()) and date.order() <= @max(from.order(), to.order());
    }

    pub fn select(self: *Calendar) void {
        switch (self.mode) {
            .single => self.selected = self.cursor,
            .range => if (self.selected == null or self.range_end != null) {
                self.selected = self.cursor;
                self.range_end = null;
            } else {
                self.range_end = self.cursor;
            },
            .multiple => {
                for (self.dates[0..self.count], 0..) |date, i| if (std.meta.eql(date, self.cursor)) {
                    self.count -= 1;
                    self.dates[i] = self.dates[self.count];
                    return;
                };
                if (self.count < self.dates.len) {
                    self.dates[self.count] = self.cursor;
                    self.count += 1;
                }
            },
        }
    }

    /// react-day-picker's keys: arrows by day and week, Page Up/Down by month
    /// (with Shift, by year), Home and End to the start and end of the week.
    pub fn key(self: *Calendar, k: Key, shift: bool) void {
        switch (k) {
            .left => self.cursor.shift(-1),
            .right => self.cursor.shift(1),
            .up => self.cursor.shift(-7),
            .down => self.cursor.shift(7),
            .page_up => self.cursor.shiftMonth(if (shift) -12 else -1),
            .page_down => self.cursor.shiftMonth(if (shift) 12 else 1),
            .home => self.cursor.shift(-@as(i32, self.column(self.cursor))),
            .end => self.cursor.shift(6 - @as(i32, self.column(self.cursor))),
        }
    }

    fn column(self: Calendar, date: Date) u8 {
        return (date.weekday() + 7 - self.week_start) % 7;
    }

    fn firstOfMonth(self: Calendar) Date {
        return .{ .year = self.cursor.year, .month = self.cursor.month, .day = 1 };
    }

    /// Rows needed for the shown month, including partial weeks.
    pub fn weeks(self: Calendar) usize {
        const lead = self.column(self.firstOfMonth());
        return (lead + self.cursor.daysInMonth() + 6) / 7;
    }

    /// Size of the grid with the given number of rows.
    pub fn size(rows: usize) [2]i32 {
        return .{ 7 * cell, cell + caption_gap + cell + @as(i32, @intCast(rows)) * cell };
    }

    pub fn monthButton(r: ui.Rect, next: bool) ui.Rect {
        return .{ .x = if (next) r.x + 6 * cell else r.x, .y = r.y, .w = cell, .h = cell };
    }

    /// The date shown at grid position `slot`, counted from the first cell.
    fn dateAt(self: Calendar, slot: usize) Date {
        var date = self.firstOfMonth();
        date.shift(@as(i32, @intCast(slot)) - @as(i32, self.column(date)));
        return date;
    }

    fn slotRect(r: ui.Rect, slot: usize) ui.Rect {
        return .{ .x = r.x + @as(i32, @intCast(slot % 7)) * cell, .y = r.y + 2 * cell + caption_gap + @as(i32, @intCast(slot / 7)) * cell, .w = cell, .h = cell };
    }

    /// The day under a point, including days from adjacent months.
    pub fn hit(self: Calendar, r: ui.Rect, x: i32, y: i32) ?Date {
        for (0..self.weeks() * 7) |slot| if (slotRect(r, slot).contains(x, y)) return self.dateAt(slot);
        return null;
    }

    pub fn draw(self: Calendar, c: anytype, r: ui.Rect, t: ui.Theme, focused: bool, hover: ?Date) void {
        // Caption and navigation.
        var buffer: [48]u8 = undefined;
        const caption = std.fmt.bufPrintSentinel(&buffer, "{s} {d}", .{ month_names[self.cursor.month - 1], @as(u32, @intCast(self.cursor.year)) }, 0) catch unreachable;
        c.center(.{ .x = r.x, .y = r.y, .w = 7 * cell, .h = cell }, caption, t.ink);
        for ([_]bool{ false, true }) |next| chevron(c, monthButton(r, next), t, next);

        for (weekday_names, 0..) |_, i| {
            const label = weekday_names[(i + self.week_start) % 7];
            c.centerSized(.{ .x = r.x + @as(i32, @intCast(i)) * cell, .y = r.y + cell + caption_gap, .w = cell, .h = cell }, label, ui.blend(t.panel, t.muted, 0.72), 12);
        }

        var focus_slot: ?usize = null;
        for (0..self.weeks() * 7) |slot| {
            const date = self.dateAt(slot);
            if (focused and std.meta.eql(date, self.cursor)) focus_slot = slot;
            self.drawDay(c, slotRect(r, slot), t, date, if (hover) |h| std.meta.eql(h, date) else false, false);
        }
        // The focus ring draws last so neighboring cells never cover it.
        if (focus_slot) |slot| self.drawDay(c, slotRect(r, slot), t, self.dateAt(slot), false, true);
    }

    fn drawDay(self: Calendar, c: anytype, box: ui.Rect, t: ui.Theme, date: Date, hovered: bool, ring: bool) void {
        const day = ui.Rect{ .x = box.x, .y = box.y + 1, .w = box.w, .h = box.h - 2 };
        const outside = !date.sameMonth(self.cursor);
        const selected = self.contains(date);
        const in_range = self.mode == .range and self.range_end != null and selected;
        const start = if (self.selected) |s| std.meta.eql(s, date) else false;
        const end = if (self.range_end) |e| std.meta.eql(e, date) else false;
        const middle = in_range and !start and !end;

        if (ring) c.rounded(.{ .x = day.x - 3, .y = day.y - 3, .w = day.w + 6, .h = day.h + 6 }, 11, ui.blend(t.panel, t.ring, 0.5));
        const fill: ?u24 = if (selected and outside) ui.blend(t.panel, t.raised, 0.5) else if (middle) t.raised else if (selected) t.accent else if (hovered) t.raised else null;
        if (fill) |color| {
            c.rounded(day, if (middle) 0 else 8, color);
            // Range ends square off toward the middle of the range.
            if (in_range and !middle and !(start and end)) {
                const toward_end = (start and self.range_end.?.order() > date.order()) or (end and self.selected.?.order() > date.order());
                c.rounded(.{ .x = if (toward_end) day.x + @divTrunc(day.w, 2) else day.x, .y = day.y, .w = @divTrunc(day.w, 2), .h = day.h }, 0, color);
            }
        } else if (ring) c.rounded(day, 8, t.panel);

        const on_primary = selected and !outside and !middle;
        const ink = if (on_primary) t.on_accent else if (outside) ui.blend(t.panel, t.muted, 0.72) else t.ink;
        var buffer: [4]u8 = undefined;
        c.center(day, std.fmt.bufPrintSentinel(&buffer, "{d}", .{date.day}, 0) catch unreachable, ink);
        if (self.today) |today| if (std.meta.eql(today, date)) {
            c.pill(.{ .x = day.x + @divTrunc(day.w, 2) - 1, .y = day.y + day.h - 7, .w = 3, .h = 3 }, if (on_primary) t.on_accent else t.accent);
        };
    }

    fn chevron(c: anytype, r: ui.Rect, t: ui.Theme, next: bool) void {
        const cx = r.x + @divTrunc(r.w, 2);
        const cy = r.y + @divTrunc(r.h, 2);
        for (0..7) |n| {
            const i = @as(i32, @intCast(n)) - 3;
            const reach: i32 = @intCast(@abs(i));
            const x = if (next) cx - 2 + 3 - reach else cx - 1 - 3 + reach;
            c.pill(.{ .x = x, .y = cy + i - 1, .w = 2, .h = 2 }, ui.blend(t.panel, t.ink, 0.8));
        }
    }
};

/// A trigger that opens a calendar in a popover and closes when a day is chosen.
pub const DatePicker = struct {
    calendar: Calendar,
    opened: bool = false,
    pub fn open(self: *DatePicker) void {
        if (self.calendar.selected) |date| self.calendar.cursor = date;
        self.opened = true;
    }
    pub fn commit(self: *DatePicker) void {
        self.calendar.select();
        self.opened = false;
    }
    /// The calendar's padded size inside its popover.
    pub fn popupSize(self: DatePicker) [2]i32 {
        const grid = Calendar.size(self.calendar.weeks());
        return .{ grid[0] + 16, grid[1] + 16 };
    }
    /// An outline trigger with a calendar icon, showing the date or a placeholder.
    pub fn drawTrigger(self: DatePicker, c: anytype, r: ui.Rect, t: ui.Theme, focused: bool, hover: f32) void {
        if (focused) c.rounded(.{ .x = r.x - 3, .y = r.y - 3, .w = r.w + 6, .h = r.h + 6 }, 11, ui.blend(t.panel, t.ring, 0.5));
        ui.raisedFace(c, r, 8, ui.blend(t.panel, t.raised, 0.35 + 0.4 * hover), t, 1.5);
        const icon = ui.Rect{ .x = r.x + 12, .y = r.y + @divTrunc(r.h, 2) - 7, .w = 14, .h = 14 };
        const line = ui.blend(t.panel, t.ink, 0.7);
        c.rounded(icon, 3, line);
        c.rounded(.{ .x = icon.x + 1, .y = icon.y + 4, .w = icon.w - 2, .h = icon.h - 5 }, 2, ui.blend(t.panel, t.raised, 0.35 + 0.4 * hover));
        for ([_]i32{ 3, 9 }) |dx| c.pill(.{ .x = icon.x + dx, .y = icon.y - 2, .w = 2, .h = 4 }, line);
        var buffer: [40]u8 = undefined;
        c.text(r.x + 36, r.y + @divTrunc(r.h, 2) - 10, self.label(&buffer), if (self.calendar.selected == null) t.muted else t.ink);
    }
    pub fn label(self: DatePicker, buffer: []u8) [:0]const u8 {
        return if (self.calendar.selected) |d| d.formatLong(buffer) else "Choose date";
    }
};

test "grid places November 2026 under Sunday-first weekdays and spans five weeks" {
    var calendar = Calendar{ .cursor = .{ .year = 2026, .month = 11, .day = 26 } };
    try std.testing.expectEqual(@as(u8, 0), (Date{ .year = 2026, .month = 11, .day = 1 }).weekday());
    try std.testing.expectEqual(@as(usize, 5), calendar.weeks());
    try std.testing.expect(std.meta.eql(calendar.dateAt(34), Date{ .year = 2026, .month = 12, .day = 5 }));
    calendar.week_start = 1;
    try std.testing.expectEqual(@as(usize, 6), calendar.weeks());
    try std.testing.expect(std.meta.eql(calendar.dateAt(0), Date{ .year = 2026, .month = 10, .day = 26 }));
}

test "keys move by week edges, months and years" {
    var calendar = Calendar{ .cursor = .{ .year = 2026, .month = 11, .day = 26 } };
    calendar.key(.home, false);
    try std.testing.expect(std.meta.eql(calendar.cursor, Date{ .year = 2026, .month = 11, .day = 22 }));
    calendar.key(.end, false);
    try std.testing.expect(std.meta.eql(calendar.cursor, Date{ .year = 2026, .month = 11, .day = 28 }));
    calendar.key(.page_up, true);
    try std.testing.expect(std.meta.eql(calendar.cursor, Date{ .year = 2025, .month = 11, .day = 28 }));
    calendar.cursor = .{ .year = 2024, .month = 1, .day = 31 };
    calendar.key(.page_down, false);
    try std.testing.expect(std.meta.eql(calendar.cursor, Date{ .year = 2024, .month = 2, .day = 29 }));
}
