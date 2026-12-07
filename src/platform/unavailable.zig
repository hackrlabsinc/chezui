//! The accessibility bridge for platforms without a native one yet, such as
//! macOS and Windows. It has the Linux bridge's interface and reports the tree
//! as unavailable, so applications build everywhere and skip publishing.
const std = @import("std");
const ui = @import("chezui");

pub const Node = opaque {};
pub const Role = @import("linux/bridge.zig").Role;

/// Every node is this placeholder; nothing reads it.
var placeholder: u8 = 0;

fn node() *Node {
    return @ptrCast(&placeholder);
}

pub fn chez_description(_: *Node, _: [*:0]const u8) void {}
pub fn chez_text(_: *Node, _: [*:0]const u8, _: c_int) void {}
pub fn chez_text_selection(_: *Node, _: c_int, _: c_int) void {}
pub fn chez_multiline_text(_: *Node, _: [*:0]const u8, _: c_int) void {}
pub fn chez_label_for(_: *Node, _: *Node, _: bool) void {}
pub fn chez_tab_panel(_: *Node, _: *Node, _: bool) void {}
pub fn chez_value_handler(_: *const fn (*anyopaque, c_uint, f64) callconv(.c) void) void {}
pub fn chez_atspi_dispatch() void {}
pub fn chez_field_description(_: *Node, _: *Node, _: [*:0]const u8, _: bool) void {}

pub fn editor(_: *Node, _: anytype, _: bool) void {}

pub const Tree = struct {
    root: *Node,
    window: *Node,
    available: bool,

    pub fn init(_: [:0]const u8, _: [:0]const u8, _: *const fn (*anyopaque, c_uint) callconv(.c) bool, _: *anyopaque) Tree {
        return .{ .root = node(), .window = node(), .available = false };
    }
    pub fn deinit(_: Tree) void {}
    pub fn addWindow(_: Tree, _: [:0]const u8) *Node {
        return node();
    }
    pub fn removeWindow(_: Tree, _: *Node) void {}
};

pub fn add(_: *Node, _: ui.AccessibleNode, _: c_uint) *Node {
    return node();
}
pub fn update(_: *Node, _: ui.AccessibleNode) void {}
pub fn remove(_: *Node, _: *Node) void {}

test "the tree reports itself unavailable, so applications skip publishing" {
    const Context = struct {
        fn activate(_: *anyopaque, _: c_uint) callconv(.c) bool {
            return false;
        }
    };
    var context: u8 = 0;
    const tree = Tree.init("app", "window", Context.activate, &context);
    defer tree.deinit();
    try std.testing.expect(!tree.available);
    const button = add(tree.window, .{ .name = "Save", .role = .button, .disabled = false, .focused = false }, 1);
    update(button, .{ .name = "Saved", .role = .button, .disabled = true, .focused = false });
    remove(tree.window, button);
}
