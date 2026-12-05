//! Pointer cursors drawn from simple shapes: a white fill with a dark outline,
//! rendered at any display scale so they stay sharp on high-density screens.
const std = @import("std");

pub const Part = union(enum) {
    rect: struct { x: f32, y: f32, w: f32, h: f32 },
    triangle: [3][2]f32,

    fn contains(self: Part, x: f32, y: f32) bool {
        return switch (self) {
            .rect => |r| x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h,
            .triangle => |p| blk: {
                const d1 = side(p[0], p[1], x, y);
                const d2 = side(p[1], p[2], x, y);
                const d3 = side(p[2], p[0], x, y);
                const negative = d1 < 0 or d2 < 0 or d3 < 0;
                const positive = d1 > 0 or d2 > 0 or d3 > 0;
                break :blk !(negative and positive);
            },
        };
    }

    fn side(a: [2]f32, b: [2]f32, x: f32, y: f32) f32 {
        return (x - b[0]) * (a[1] - b[1]) - (a[0] - b[0]) * (y - b[1]);
    }

    /// The same part flipped left to right within a cursor `width` wide.
    fn mirrored(self: Part, width: f32) Part {
        return switch (self) {
            .rect => |r| .{ .rect = .{ .x = width - r.x - r.w, .y = r.y, .w = r.w, .h = r.h } },
            .triangle => |p| .{ .triangle = .{
                .{ width - p[0][0], p[0][1] },
                .{ width - p[1][0], p[1][1] },
                .{ width - p[2][0], p[2][1] },
            } },
        };
    }
};

/// A cursor in points: its size, the hot spot that points at things, and its parts.
pub const CursorShape = struct {
    width: u32,
    height: u32,
    hot_x: u32,
    hot_y: u32,
    parts: []const Part,
    mirror: bool = false,

    fn contains(self: CursorShape, x: f32, y: f32) bool {
        const w: f32 = @floatFromInt(self.width);
        for (self.parts) |part| {
            const p = if (self.mirror) part.mirrored(w) else part;
            if (p.contains(x, y)) return true;
        }
        return false;
    }

    /// The shape flipped left to right, such as a trim cursor for the opposite edge.
    pub fn flipped(self: CursorShape) CursorShape {
        var result = self;
        result.mirror = !self.mirror;
        result.hot_x = self.width - self.hot_x;
        return result;
    }

    /// Renders the cursor at `scale` pixels per point into RGBA pixels,
    /// `width * scale` by `height * scale`, with a one-point outline.
    pub fn rasterize(self: CursorShape, allocator: std.mem.Allocator, scale: u32) ![]u8 {
        const w = self.width * scale;
        const h = self.height * scale;
        const fill = try allocator.alloc(f32, w * h);
        defer allocator.free(fill);
        const samples = 4;
        const s: f32 = @floatFromInt(scale);
        for (0..h) |py| for (0..w) |px| {
            var hits: u32 = 0;
            for (0..samples) |sy| for (0..samples) |sx| {
                const x = (@as(f32, @floatFromInt(px)) + (@as(f32, @floatFromInt(sx)) + 0.5) / samples) / s;
                const y = (@as(f32, @floatFromInt(py)) + (@as(f32, @floatFromInt(sy)) + 0.5) / samples) / s;
                if (self.contains(x, y)) hits += 1;
            };
            fill[py * w + px] = @as(f32, @floatFromInt(hits)) / (samples * samples);
        };

        const pixels = try allocator.alloc(u8, w * h * 4);
        // The outline is the fill grown by one point in every direction.
        const radius: i32 = @intCast(scale);
        for (0..h) |py| for (0..w) |px| {
            var outline: f32 = 0;
            var dy = -radius;
            while (dy <= radius) : (dy += 1) {
                var dx = -radius;
                while (dx <= radius) : (dx += 1) {
                    if (dx * dx + dy * dy > radius * radius) continue;
                    const x = @as(i32, @intCast(px)) + dx;
                    const y = @as(i32, @intCast(py)) + dy;
                    if (x < 0 or y < 0 or x >= w or y >= h) continue;
                    outline = @max(outline, fill[@as(usize, @intCast(y)) * w + @as(usize, @intCast(x))]);
                }
            }
            const f = fill[py * w + px];
            const alpha = @max(f, outline);
            const white: u8 = if (alpha > 0) @intFromFloat(@round(255 * f / alpha)) else 0;
            const i = (py * w + px) * 4;
            pixels[i] = white;
            pixels[i + 1] = white;
            pixels[i + 2] = white;
            pixels[i + 3] = @intFromFloat(@round(255 * alpha));
        };
        return pixels;
    }
};

test "cursors render a white fill inside a dark outline at any scale" {
    const bar = CursorShape{ .width = 8, .height = 8, .hot_x = 2, .hot_y = 4, .parts = &.{.{ .rect = .{ .x = 3, .y = 2, .w = 2, .h = 4 } }} };
    for ([_]u32{ 1, 2 }) |scale| {
        const pixels = try bar.rasterize(std.testing.allocator, scale);
        defer std.testing.allocator.free(pixels);
        const w = 8 * scale;
        const at = struct {
            fn f(p: []const u8, width: u32, x: u32, y: u32) [2]u8 {
                const i = (y * width + x) * 4;
                return .{ p[i], p[i + 3] };
            }
        }.f;
        // Inside: opaque white. Just outside: opaque black. Far away: clear.
        try std.testing.expectEqual([2]u8{ 255, 255 }, at(pixels, w, 4 * scale, 4 * scale));
        try std.testing.expectEqual([2]u8{ 0, 255 }, at(pixels, w, 2 * scale, 4 * scale));
        try std.testing.expectEqual([2]u8{ 0, 0 }, at(pixels, w, 0, 0));
    }
    const left = CursorShape{ .width = 8, .height = 8, .hot_x = 2, .hot_y = 4, .parts = &.{.{ .rect = .{ .x = 1, .y = 2, .w = 2, .h = 4 } }} };
    const right = left.flipped();
    try std.testing.expectEqual(@as(u32, 6), right.hot_x);
    try std.testing.expect(right.contains(5.5, 3) and !right.contains(1.5, 3));
    const arrow = Part{ .triangle = .{ .{ 0, 0 }, .{ 4, 2 }, .{ 0, 4 } } };
    try std.testing.expect(arrow.contains(1, 2) and !arrow.contains(3.5, 0.5));
}
