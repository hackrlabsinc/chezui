const std = @import("std");
const ui = @import("root.zig");

/// The query is temporary; only choosing an enabled result changes the value.
pub fn Combobox(comptime max_options: usize, comptime text_bytes: usize) type {
    return struct {
        const Self = @This();
        source: []const ui.Select.Option,
        picker: ui.Select,
        editor: ui.Input(text_bytes) = .{},
        results: [max_options]ui.Select.Option = undefined,
        indices: [max_options]usize = undefined,
        count: usize = 0,
        cursor: usize = 0,
        revision: usize = 0,
        free_text: bool = false,

        pub fn init(name: [:0]const u8, options: []const ui.Select.Option) !Self {
            if (options.len > max_options) return error.TooManyOptions;
            for (options) |option| {
                _ = try ui.Input(text_bytes).init(option.label);
            }
            const picker = try ui.Select.init(name, options);
            return .{ .source = options, .picker = picker, .editor = try ui.Input(text_bytes).init(options[picker.selected].label) };
        }
        pub fn open(self: *Self) void {
            if (self.picker.opened) return;
            self.picker.open();
            if (!self.free_text) self.editor = .{};
            self.filter();
            if (!self.free_text) self.cursor = self.picker.selected;
        }
        pub fn cancel(self: *Self) void {
            self.picker.cancel();
            if (!self.free_text) self.editor = ui.Input(text_bytes).init(self.source[self.picker.selected].label) catch unreachable;
        }
        pub fn filter(self: *Self) void {
            self.count = 0;
            self.cursor = max_options;
            for (self.source, 0..) |option, i| {
                if (std.ascii.findIgnoreCase(option.label, self.editor.value()) == null) continue;
                self.indices[self.count] = i;
                self.results[self.count] = option;
                if (self.cursor == max_options and !option.disabled) self.cursor = self.count;
                self.count += 1;
            }
            self.revision +%= 1;
        }
        pub fn insert(self: *Self, text: []const u8) !void {
            if (!self.picker.opened) self.open();
            try self.editor.insert(text);
            self.filter();
        }
        pub fn commit(self: *Self, index: usize) bool {
            if (index >= self.count or !self.picker.commit(self.indices[index])) return false;
            if (self.free_text) self.editor = ui.Input(text_bytes).init(self.source[self.picker.selected].label) catch unreachable;
            self.cancel();
            return true;
        }
        pub fn view(self: *const Self) ui.Select {
            var v = self.picker;
            v.options = self.results[0..self.count];
            v.active = self.cursor;
            v.selected = max_options;
            for (self.indices[0..self.count], 0..) |source, i| if (if (self.free_text) std.mem.eql(u8, self.editor.value(), self.source[source].label) else source == self.picker.selected) {
                v.selected = i;
                break;
            };
            return v;
        }
        pub fn move(self: *Self, forward: bool) void {
            if (!self.picker.opened) {
                self.open();
                return;
            }
            if (self.cursor >= self.count) return;
            var v = self.view();
            v.move(forward);
            self.cursor = v.active;
        }
        pub fn popup(self: *const Self, r: ui.Rect, bottom: i32) ui.Rect {
            var v = self.view();
            if (v.options.len == 0) v.options = &.{.{ .label = "No matches", .disabled = true }};
            return v.popup(r, bottom);
        }
        pub fn drawPopup(self: *const Self, c: anytype, p: ui.Rect, t: ui.Theme) void {
            var v = self.view();
            if (v.options.len == 0) v.options = &.{.{ .label = "No matches", .disabled = true }};
            v.drawPopup(c, p, t);
        }
    };
}
