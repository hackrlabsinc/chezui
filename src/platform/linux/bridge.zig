const std = @import("std");
const ui = @import("chezui");

pub const Node = opaque {};
pub const Role = enum(c_int) { application, window, group, button, toggle, radio, checkbox, slider, meter, tab_list, tab, tab_panel, label, entry, spin_button, form, select, list_box, option, combobox, dialog, alert_dialog, image, separator, notification, toolbar, link, tooltip, menu, menu_item, table, table_row, column_header, table_cell, scroll_area, check_menu_item };
pub extern fn chez_description(node: *Node, text: [*:0]const u8) void;
pub extern fn chez_text(node: *Node, text: [*:0]const u8, caret: c_int) void;
pub extern fn chez_text_selection(node: *Node, start: c_int, end: c_int) void;
/// Publishes an editor's text, caret, and selection, in characters.
pub fn editor(node: *Node, field: anytype, multiline: bool) void {
    const text = field.value();
    if (multiline) chez_multiline_text(node, text.ptr, @intCast(field.offset())) else chez_text(node, text.ptr, @intCast(field.offset()));
    const range = field.selection() orelse [2]usize{ field.caret, field.caret };
    const start = std.unicode.utf8CountCodepoints(text[0..range[0]]) catch 0;
    const end = std.unicode.utf8CountCodepoints(text[0..range[1]]) catch 0;
    chez_text_selection(node, @intCast(start), @intCast(end));
}
pub extern fn chez_multiline_text(node: *Node, text: [*:0]const u8, caret: c_int) void;
pub extern fn chez_label_for(label: *Node, entry: *Node, link: bool) void;
pub extern fn chez_tab_panel(tab: *Node, panel: *Node, link: bool) void;
extern fn chez_selected(node: *Node, selected: bool) void;
extern fn chez_value(node: *Node, min: f64, max: f64, current: f64, increment: f64) void;
pub extern fn chez_value_handler(handler: *const fn (*anyopaque, c_uint, f64) callconv(.c) void) void;
extern fn chez_node(parent: ?*Node, role: Role, name: [*:0]const u8, id: c_uint) *Node;
extern fn chez_remove(parent: *Node, child: *Node) void;
extern fn chez_state(node: *Node, enabled: bool, focused: bool, pressed: bool) void;
extern fn chez_expanded(node: *Node, expanded: bool) void;
extern fn chez_atspi_start(root: *Node, callback: *const fn (*anyopaque, c_uint) callconv(.c) bool, context: *anyopaque) bool;
pub extern fn chez_atspi_dispatch() void;
extern fn chez_atspi_stop(root: *Node) void;

pub const Tree = struct {
    root: *Node,
    window: *Node,
    available: bool,

    pub fn init(name: [:0]const u8, title: [:0]const u8, callback: *const fn (*anyopaque, c_uint) callconv(.c) bool, context: *anyopaque) Tree {
        const root = chez_node(null, .application, name.ptr, 0);
        return .{ .root = root, .window = chez_node(root, .window, title.ptr, 0), .available = chez_atspi_start(root, callback, context) };
    }
    pub fn deinit(self: Tree) void {
        chez_atspi_stop(self.root);
    }

    /// Another window of the app, beside the first, such as a panel moved
    /// out of it. Remove it with `removeWindow` when it closes.
    pub fn addWindow(self: Tree, title: [:0]const u8) *Node {
        return chez_node(self.root, .window, title.ptr, 0);
    }

    pub fn removeWindow(self: Tree, window: *Node) void {
        chez_remove(self.root, window);
    }
};

pub fn add(parent: *Node, info: ui.AccessibleNode, id: c_uint) *Node {
    const role: Role = switch (info.role) {
        .button => .button,
        .toggle_button => .toggle,
        .group => .group,
        .radio => .radio,
        .checkbox => .checkbox,
        .slider => .slider,
        .meter => .meter,
        .tab_list => .tab_list,
        .tab => .tab,
        .tab_panel => .tab_panel,
        .label => .label,
        .entry => .entry,
        .spin_button => .spin_button,
        .form => .form,
        .select => .select,
        .list_box => .list_box,
        .option => .option,
        .combobox => .combobox,
        .dialog => .dialog,
        .alert_dialog => .alert_dialog,
        .image => .image,
        .separator => .separator,
        .notification => .notification,
        .toolbar => .toolbar,
        .link => .link,
        .tooltip => .tooltip,
        .menu => .menu,
        .menu_item => .menu_item,
        .table => .table,
        .table_row => .table_row,
        .column_header => .column_header,
        .table_cell => .table_cell,
        .scroll_area => .scroll_area,
        .check_menu_item => .check_menu_item,
    };
    const child = chez_node(parent, role, info.name.ptr, id);
    update(child, info);
    return child;
}
extern fn chez_name(node: *Node, name: [*:0]const u8) void;
pub fn update(node: *Node, info: ui.AccessibleNode) void {
    chez_name(node, info.name.ptr);
    chez_validation(node, info.required, info.invalid);
    if (info.selected) |selected| chez_selected(node, selected);
    if (info.expanded) |open| chez_expanded(node, open);
    if (info.range) |r| chez_value(node, r.min, r.max, r.value, info.increment);
    chez_state(node, !info.disabled, info.focused, info.pressed orelse false);
}
pub const remove = chez_remove;
extern fn chez_validation(node: *Node, required: bool, invalid: bool) void;
pub extern fn chez_field_description(entry: *Node, description: *Node, message: [*:0]const u8, link: bool) void;
