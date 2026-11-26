const ui = @import("root.zig");

/// Suggestions assist typing; the editor's current text is always the value.
pub fn Autocomplete(comptime max_options: usize, comptime text_bytes: usize) type {
    return struct {
        control: ui.Combobox(max_options, text_bytes),
        pub fn init(name: [:0]const u8, options: []const ui.Select.Option, initial: []const u8) !@This() {
            var control = try ui.Combobox(max_options, text_bytes).init(name, options);
            control.free_text = true;
            control.editor = try ui.Input(text_bytes).init(initial);
            return .{ .control = control };
        }
        pub fn value(self: *const @This()) [:0]const u8 {
            return self.control.editor.value();
        }
    };
}
