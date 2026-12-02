const ui = @import("root.zig");

pub fn Command(comptime capacity: usize) type {
    return struct {
        const Self = @This();
        dialog: ui.Dialog,
        query: ui.Autocomplete(capacity, 128),
        pub fn init(name: [:0]const u8, actions: []const ui.Select.Option) !Self {
            return .{ .dialog = .{ .title = name, .origin_top = true, .show_title = false }, .query = try ui.Autocomplete(capacity, 128).init("Search commands", actions, "") };
        }
        pub fn open(self: *Self) void {
            self.query.control.cancel();
            self.query.control.editor = .{};
            self.query.control.open();
            self.dialog.open(0);
        }
        pub fn execute(self: *Self, index: usize) ?usize {
            if (!self.dialog.opened or !self.query.control.commit(index)) return null;
            self.dialog.close();
            return self.query.control.picker.selected;
        }
    };
}
