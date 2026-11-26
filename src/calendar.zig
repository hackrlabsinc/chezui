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

    fn firstWeekday(self: Date) usize {
        const offsets = [_]i32{ 0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4 };
        const y = self.year - @as(i32, @intFromBool(self.month < 3));
        return @intCast(@mod(y + @divFloor(y, 4) - @divFloor(y, 100) + @divFloor(y, 400) + offsets[self.month - 1], 7));
    }

    pub fn format(self: Date, buffer: []u8) [:0]const u8 {
        return std.fmt.bufPrintSentinel(buffer, "{d}-{d:0>2}-{d:0>2}", .{ @as(u32, @intCast(self.year)), self.month, self.day }, 0) catch unreachable;
    }
};

pub const Calendar = struct {
    cursor: Date,
    selected: ?Date = null,
    mode: enum { single, range, multiple } = .single,
    range_end: ?Date = null,
    /// Caller-owned storage, used only for multiple selection.
    dates: []Date = &.{},
    count: usize = 0,

    fn ordinal(date: Date) i64 {
        return @as(i64, date.year) * 512 + @as(i64, date.month) * 32 + date.day;
    }
    pub fn contains(self: Calendar, date: Date) bool {
        if (self.mode == .multiple) {
            for (self.dates[0..self.count]) |d| if (std.meta.eql(d, date)) return true;
            return false;
        }
        const from = self.selected orelse return false;
        const to = if (self.mode == .range) self.range_end orelse from else from;
        return ordinal(date) >= @min(ordinal(from), ordinal(to)) and ordinal(date) <= @max(ordinal(from), ordinal(to));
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

    pub fn cell(self: Calendar, r: ui.Rect, day: u8) ui.Rect {
        const pos = self.cursor.firstWeekday() + day - 1;
        const width = @divTrunc(r.w - 16, 7);
        return .{ .x = r.x + 8 + @as(i32, @intCast(pos % 7)) * width, .y = r.y + 60 + @as(i32, @intCast(pos / 7)) * 30, .w = width, .h = 28 };
    }

    pub fn hit(self: Calendar, r: ui.Rect, x: i32, y: i32) ?u8 {
        for (1..self.cursor.daysInMonth() + 1) |d| if (self.cell(r, @intCast(d)).contains(x, y)) return @intCast(d);
        return null;
    }

    pub fn monthButton(r: ui.Rect, next: bool) ui.Rect {
        return .{ .x = r.x + r.w - (if (next) @as(i32, 40) else 76), .y = r.y + 4, .w = 32, .h = 28 };
    }
    pub fn draw(self: Calendar, c: anytype, r: ui.Rect, t: ui.Theme, focused: bool) void {
        const months = [_][]const u8{ "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" };
        var buffer: [48]u8 = undefined;
        c.rounded(r, 9, t.panel);
        c.text(r.x + 12, r.y + 8, std.fmt.bufPrintSentinel(&buffer, "{s} {d}", .{ months[self.cursor.month - 1], @as(u32, @intCast(self.cursor.year)) }, 0) catch unreachable, t.ink);
        for ([_]bool{ false, true }) |next| {
            const button = monthButton(r, next);
            c.rounded(button, 6, t.raised);
            c.center(button, if (next) "›" else "‹", t.ink);
        }
        const w = @divTrunc(r.w - 16, 7);
        for ([_][:0]const u8{ "Mo", "Tu", "We", "Th", "Fr", "Sa", "Su" }, 0..) |label, i| c.center(.{ .x = r.x + 8 + w * @as(i32, @intCast(i)), .y = r.y + 34, .w = w, .h = 22 }, label, t.muted);
        for (1..self.cursor.daysInMonth() + 1) |n| {
            const d: u8 = @intCast(n);
            const box = self.cell(r, d);
            var date = self.cursor;
            date.day = d;
            const selected = self.contains(date);
            if (selected) c.rounded(box, 6, t.accent);
            c.center(box, std.fmt.bufPrintSentinel(&buffer, "{d}", .{d}, 0) catch unreachable, if (selected) t.on_accent else t.ink);
            if (focused and self.cursor.day == d) c.pill(.{ .x = box.x + 7, .y = box.y + 25, .w = box.w - 14, .h = 2 }, if (selected) t.on_accent else t.accent);
        }
    }
};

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
};
