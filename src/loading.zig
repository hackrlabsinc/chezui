const std = @import("std");
const ui = @import("root.zig");

pub const Spinner = struct {
    pub fn draw(_: Spinner, c: anytype, r: ui.Rect, t: ui.Theme, ticks: u64, reduced: bool) void {
        const phase: usize = if (reduced) 0 else @intCast(@mod(ticks / 90, 8));
        const radius: f32 = @floatFromInt(@divTrunc(@min(r.w, r.h), 2) - 3);
        for (0..8) |i| {
            const angle = @as(f32, @floatFromInt(i)) * std.math.pi / 4;
            const x = r.x + @divTrunc(r.w, 2) + @as(i32, @intFromFloat(@round(@cos(angle) * radius)));
            const y = r.y + @divTrunc(r.h, 2) + @as(i32, @intFromFloat(@round(@sin(angle) * radius)));
            const strength = @as(f32, @floatFromInt((i + 8 - phase) % 8)) / 8;
            c.pill(.{ .x = x - 2, .y = y - 2, .w = 5, .h = 5 }, ui.blend(t.raised, t.ink, strength));
        }
    }
};
pub const Skeleton = struct {
    radius: i32 = 5,
    pub fn draw(self: Skeleton, c: anytype, r: ui.Rect, t: ui.Theme, ticks: u64, reduced: bool) void {
        const angle = @as(f32, @floatFromInt(ticks % 1600)) * std.math.pi / 800;
        const lift: f32 = if (reduced) 0 else (1 - @cos(angle)) * 0.04;
        c.rounded(r, self.radius, ui.blend(t.raised, t.ink, lift));
    }
};
