const ui = @import("root.zig");

/// Bottom sheet with two snap points. Drag its handle down past the lower
/// snap point to dismiss, or use the host's keyboard close action.
/// Bottom sheet with two snap points. Drag its handle up to expand, or down
/// past the lower snap point to dismiss; the host's keyboard close action also works.
/// Motion follows Coss: 450 ms `cubic-bezier(.32,.72,0,1)`, and a swipe that
/// dismisses finishes faster the harder it was thrown.
pub const Drawer = struct {
    dialog: ui.Dialog,
    expanded: bool = false,
    drag_start: ?i32 = null,
    /// Vertical offset from the snap point, following the pointer and then settling.
    offset: ui.Transition = .{ .ease = ui.Ease.drawer },
    size: ui.Transition = .{ .ease = ui.Ease.drawer },
    parent: ?*Drawer = null,
    child: ?*Drawer = null,
    last_y: i32 = 0,
    velocity: f32 = 0,

    pub fn init(title: [:0]const u8) Drawer {
        return .{ .dialog = .{ .title = title, .enter_scale = 1, .fade = false, .duration_ms = ui.duration.drawer, .reveal = .{ .ease = ui.Ease.drawer } } };
    }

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
    /// How far the panel extends below the window edge.
    pub const overhang = 16;
    pub fn bounds(self: Drawer, v: ui.Rect) ui.Rect {
        const low: f32 = @floatFromInt(@min(250, @divTrunc(v.h, 2)));
        const high: f32 = @floatFromInt(@divTrunc(v.h * 3, 4));
        const h = low + (high - low) * self.size.value;
        const y = @as(f32, @floatFromInt(v.y + v.h)) - h * self.dialog.reveal.value + self.offset.value;
        // The panel keeps its full height while sliding, so its contents travel with it,
        // and extends past the window so only its top corners are rounded.
        return .{ .x = v.x, .y = @intFromFloat(@round(y)), .w = v.w, .h = @as(i32, @intFromFloat(@round(h))) + overhang };
    }
    pub fn begin(self: *Drawer, y: i32) void {
        self.drag_start = y - @as(i32, @intFromFloat(@round(self.offset.value)));
        self.last_y = y;
        self.velocity = 0;
    }
    pub fn move(self: *Drawer, y: i32) void {
        const start = self.drag_start orelse return;
        // Resist dragging above the expanded snap point.
        var d: f32 = @floatFromInt(y - start);
        if (d < -120) d = -120 + (d + 120) * 0.2;
        self.offset.set(@min(d, 400));
        self.velocity = self.velocity * 0.6 + @as(f32, @floatFromInt(y - self.last_y)) * 0.4;
        self.last_y = y;
    }
    pub fn release(self: *Drawer) void {
        if (self.drag_start == null) return;
        self.drag_start = null;
        const d = self.offset.value;
        const flung = self.velocity > 12;
        if (d < -35 or self.velocity < -12) {
            self.expanded = true;
        } else if (d > 45 or flung) {
            if (self.expanded) self.expanded = false else {
                // Faster throws finish sooner: Coss scales the exit by swipe strength.
                const strength = std.math.clamp(1 - self.velocity / 60, 0.35, 1);
                self.dialog.duration_ms = @intFromFloat(400 * strength);
                self.close();
            }
        }
    }
    pub fn advance(self: *Drawer, dt: u64, reduced: bool) bool {
        var moving = self.dialog.advance(dt, reduced);
        if (self.drag_start == null) {
            if (self.dialog.opened) {
                moving = self.offset.advance(0, dt, ui.duration.drawer, reduced) or moving;
            } else if (self.dialog.reveal.value == 0) {
                self.offset.set(0);
                self.size.set(0);
                self.expanded = false;
                self.dialog.duration_ms = ui.duration.drawer;
            }
        }
        moving = self.size.advance(if (self.expanded) 1 else 0, dt, ui.duration.drawer, reduced) or moving;
        return moving;
    }
};
const std = @import("std");
