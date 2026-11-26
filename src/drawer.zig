const ui = @import("root.zig");

/// Bottom sheet with two snap points. Drag its handle down past the lower
/// snap point to dismiss, or use the host's keyboard close action.
pub const Drawer = struct {
    dialog: ui.Dialog,
    expanded: bool = false,
    drag_start: ?i32 = null,
    displacement: i32 = 0,
    parent: ?*Drawer = null,
    child: ?*Drawer = null,

    /// Route input to the top drawer while leaving ancestor surfaces visible.
    pub fn top(self: *Drawer) *Drawer {
        return if (self.child) |child| child.top() else self;
    }
    pub fn openChild(self: *Drawer, child: *Drawer) bool {
        if (!self.dialog.opened or self.child != null or child.dialog.opened or child.parent != null or self == child) return false;
        self.child = child;
        child.parent = self;
        child.dialog.open(0);
        return true;
    }
    pub fn close(self: *Drawer) void {
        if (self.child) |child| child.close();
        if (self.parent) |parent| parent.child = null;
        self.parent = null;
        self.dialog.close();
    }
    pub fn bounds(self: Drawer, v: ui.Rect) ui.Rect {
        const h = if (self.expanded) @divTrunc(v.h * 3, 4) else @min(250, @divTrunc(v.h, 2));
        const y = v.y + v.h - @as(i32, @intFromFloat(@as(f32, @floatFromInt(h)) * self.dialog.reveal.value)) + self.displacement;
        return .{ .x = v.x, .y = y, .w = v.w, .h = @max(1, v.y + v.h - y) };
    }
    pub fn begin(self: *Drawer, y: i32) void {
        self.drag_start = y;
        self.displacement = 0;
    }
    pub fn move(self: *Drawer, y: i32) void {
        if (self.drag_start) |start| self.displacement = std.math.clamp(y - start, -120, 180);
    }
    pub fn release(self: *Drawer) void {
        if (self.drag_start == null) return;
        if (self.displacement < -35) self.expanded = true else if (self.displacement > 45) {
            if (self.expanded) self.expanded = false else self.close();
        }
        self.drag_start = null;
        self.displacement = 0;
    }
};
const std = @import("std");
