const ui = @import("root.zig");

/// Only `choose(.confirm)` returns true. The caller owns the side effect.
pub const AlertDialog = struct {
    pub const Choice = enum { cancel, confirm };
    dialog: ui.Dialog,
    description: [:0]const u8,
    cancel_button: ui.Button = .{ .label = "Cancel" },
    confirm_button: ui.Button,

    pub fn init(title: [:0]const u8, description: [:0]const u8, confirm_label: [:0]const u8) AlertDialog {
        return .{ .dialog = .{ .title = title }, .description = description, .confirm_button = .{ .label = confirm_label } };
    }
    pub fn open(self: *AlertDialog) void {
        self.dialog.open(0);
    }
    pub fn cancel(self: *AlertDialog) void {
        self.dialog.close();
    }
    pub fn choose(self: *AlertDialog, choice: Choice) bool {
        if (!self.dialog.opened) return false;
        if (choice == .confirm and self.confirm_button.disabled) return false;
        self.cancel();
        return choice == .confirm;
    }
    pub fn node(self: AlertDialog) ui.AccessibleNode {
        return .{ .name = self.dialog.title, .role = .alert_dialog, .focused = false, .disabled = false };
    }
};
