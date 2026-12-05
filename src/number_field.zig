const std = @import("std");
const ui = @import("root.zig");

/// Keeps incomplete edits (such as "-") separate from the committed integer.
pub const NumberField = struct {
    label: [:0]const u8,
    range: ui.Range,
    step: i32,
    editor: ui.Input(16) = .{},
    disabled: bool = false,

    pub fn init(label: [:0]const u8, min: i32, max: i32, initial: i32, step: i32) !NumberField {
        if (min >= max or step <= 0) return error.InvalidRange;
        var field = NumberField{ .label = label, .range = .{ .min = @floatFromInt(min), .max = @floatFromInt(max) }, .step = step };
        field.set(@floatFromInt(initial));
        return field;
    }
    fn format(self: *NumberField) void {
        var buf: [16]u8 = undefined;
        const text = std.fmt.bufPrint(&buf, "{d}", .{@as(i32, @intFromFloat(self.range.value))}) catch unreachable;
        self.editor = ui.Input(16).init(text) catch unreachable;
    }
    pub fn set(self: *NumberField, value: f64) void {
        if (self.disabled or !std.math.isFinite(value)) return;
        self.range.value = @round(std.math.clamp(value, self.range.min, self.range.max));
        self.format();
    }
    pub fn commit(self: *NumberField) void {
        const parsed = std.fmt.parseInt(i64, self.editor.value(), 10) catch {
            self.format();
            return;
        };
        self.set(@floatFromInt(parsed));
    }
    pub fn cancel(self: *NumberField) void {
        self.format();
    }
    pub fn adjust(self: *NumberField, up: bool) void {
        if (self.disabled) return;
        self.commit();
        const delta: f64 = @floatFromInt(self.step);
        self.set(self.range.value + if (up) delta else -delta);
    }
    pub fn insert(self: *NumberField, text: []const u8) void {
        if (self.disabled) return;
        var draft = self.editor;
        draft.insert(text) catch return;
        for (draft.value(), 0..) |byte, i| if (!std.ascii.isDigit(byte) and !(byte == '-' and i == 0 and self.range.min < 0)) return;
        self.editor = draft;
    }
    pub fn node(self: *const NumberField, focus: bool) ui.AccessibleNode {
        return .{ .name = self.label, .role = .spin_button, .range = self.range, .increment = @floatFromInt(self.step), .focused = focus and !self.disabled, .disabled = self.disabled };
    }
    pub fn button(self: *const NumberField, up: bool) ui.Button {
        return .{ .label = if (up) "+" else "−", .disabled = self.disabled or (if (up) self.range.value >= self.range.max else self.range.value <= self.range.min) };
    }
    pub fn editRect(r: ui.Rect) ui.Rect {
        return .{ .x = r.x, .y = r.y, .w = r.w - 96, .h = r.h };
    }
    pub fn stepRect(r: ui.Rect, up: bool) ui.Rect {
        return .{ .x = r.x + r.w - if (up) @as(i32, 42) else 90, .y = r.y, .w = 42, .h = r.h };
    }
    pub fn draw(self: *const NumberField, c: anytype, r: ui.Rect, t: ui.Theme, focus: bool) void {
        self.drawHovered(c, r, t, focus, &.{});
    }
    pub fn drawHovered(self: *const NumberField, c: anytype, r: ui.Rect, t: ui.Theme, focus: bool, hover: []const f32) void {
        c.rounded(r, 8, t.background);
        self.editor.drawContent(c, editRect(r), t, focus);
        for ([_]bool{ false, true }, 0..) |up, i| {
            var b = stepRect(r, up);
            b.x += 3;
            b.y += 3;
            b.w -= 6;
            b.h -= 6;
            self.button(up).drawQuiet(c, b, t, if (i < hover.len) hover[i] else 0);
        }
    }
};

test "signed drafts, invalid commits and saturated steps" {
    var field = try NumberField.init("Offset", -5, 5, 1, 2);
    field.editor = .{};
    field.insert("-");
    field.insert("x");
    field.commit();
    try std.testing.expectEqualStrings("1", field.editor.value());
    field.editor = .{};
    field.insert("-4");
    field.adjust(false);
    try std.testing.expectEqualStrings("-5", field.editor.value());
    try std.testing.expect(field.button(false).disabled);
}
