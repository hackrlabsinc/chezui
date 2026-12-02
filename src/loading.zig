const std = @import("std");
const ui = @import("root.zig");

/// Coss's `Loader2` ring, turning once per second. Reduced motion holds it still.
pub const Spinner = struct {
    pub fn draw(_: Spinner, c: anytype, r: ui.Rect, t: ui.Theme, ticks: u64, reduced: bool) void {
        const turn: f32 = if (reduced) 0.75 else @as(f32, @floatFromInt(ticks % ui.duration.spinner_turn)) / ui.duration.spinner_turn;
        c.arc(r, turn, t.ink);
    }
};

/// A placeholder block. Coss sweeps one shared highlight across every skeleton
/// in the window every 2 s, so neighboring blocks shimmer in step.
pub const Skeleton = struct {
    radius: i32 = 5,
    pub fn draw(self: Skeleton, c: anytype, r: ui.Rect, viewport: ui.Rect, t: ui.Theme, ticks: u64, reduced: bool) void {
        const base = ui.blend(t.panel, t.ink, 0.09);
        c.rounded(r, self.radius, base);
        if (reduced) return;
        // The gradient spans twice the viewport and slides left by that width per cycle.
        const span: f32 = @floatFromInt(viewport.w * 2);
        const phase = @as(f32, @floatFromInt((ticks + ui.duration.skeleton_cycle / 2) % ui.duration.skeleton_cycle)) / ui.duration.skeleton_cycle;
        const center = @as(f32, @floatFromInt(viewport.x)) + span * (0.5 - phase);
        const band: i32 = @intFromFloat(span * 0.1);
        const clipped = c.clipTo(r);
        defer clipped.unclip(c);
        const light = t.panel > 0x808080;
        clipped.glow(.{ .x = @as(i32, @intFromFloat(center)) - @divTrunc(band, 2), .y = r.y - 4, .w = band, .h = r.h + 8 }, span * 0.04, 0xffffff, if (light) 0.64 else 0.06);
    }
};
