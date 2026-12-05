//! Geometry for anti-aliased lines: where a polyline's edges run at each of
//! its points, so a backend can draw it as one band of triangles.
const std = @import("std");

/// The farthest a join's corner reaches, in half-widths of the line. Sharper
/// corners are cut short rather than spiking far past the point.
pub const miter_limit = 4;

/// The offset from `points[i]` to the line's edge on one side, for a line
/// whose half-width is 1: the normal at an end, the mitre at a join.
pub fn miter(points: []const [2]f32, i: usize) [2]f32 {
    const before = normalBefore(points, i);
    const after = normalAfter(points, i);
    const a = before orelse after orelse return .{ 0, 0 };
    const b = after orelse a;
    const sum = [2]f32{ a[0] + b[0], a[1] + b[1] };
    const length = @sqrt(sum[0] * sum[0] + sum[1] * sum[1]);
    // A line that turns straight back has no mitre.
    if (length < 1e-6) return a;
    const unit = [2]f32{ sum[0] / length, sum[1] / length };
    const cosine = unit[0] * a[0] + unit[1] * a[1];
    const reach = @min(1 / cosine, miter_limit);
    return .{ unit[0] * reach, unit[1] * reach };
}

/// The normal of the nearest segment with a length that ends at `points[i]`
/// or before it.
fn normalBefore(points: []const [2]f32, i: usize) ?[2]f32 {
    var j = i;
    while (j > 0) : (j -= 1) if (normal(points[j - 1], points[j])) |n| return n;
    return null;
}

/// The normal of the nearest segment with a length that starts at `points[i]`
/// or after it.
fn normalAfter(points: []const [2]f32, i: usize) ?[2]f32 {
    var j = i;
    while (j + 1 < points.len) : (j += 1) if (normal(points[j], points[j + 1])) |n| return n;
    return null;
}

/// The unit normal of the segment from `from` to `to`, or null when it has no length.
fn normal(from: [2]f32, to: [2]f32) ?[2]f32 {
    const dx = to[0] - from[0];
    const dy = to[1] - from[1];
    const length = @sqrt(dx * dx + dy * dy);
    if (length < 1e-6) return null;
    return .{ -dy / length, dx / length };
}

fn expectNear(expected: [2]f32, actual: [2]f32) !void {
    try std.testing.expectApproxEqAbs(expected[0], actual[0], 1e-5);
    try std.testing.expectApproxEqAbs(expected[1], actual[1], 1e-5);
}

test "a straight line's edges run beside it" {
    const line = [_][2]f32{ .{ 0, 0 }, .{ 10, 0 }, .{ 20, 0 } };
    for (0..line.len) |i| try expectNear(.{ 0, 1 }, miter(&line, i));
}

test "a right angle's corner reaches out by the square root of two" {
    const corner = [_][2]f32{ .{ 0, 0 }, .{ 10, 0 }, .{ 10, 10 } };
    try expectNear(.{ -1, 1 }, miter(&corner, 1));
}

test "sharp corners are cut short, and points without a segment still get an edge" {
    const spike = [_][2]f32{ .{ 0, 0 }, .{ 10, 0.1 }, .{ 0, 0.2 } };
    const m = miter(&spike, 1);
    try std.testing.expectApproxEqAbs(@as(f32, miter_limit), @sqrt(m[0] * m[0] + m[1] * m[1]), 1e-4);
    const repeated = [_][2]f32{ .{ 0, 0 }, .{ 0, 0 }, .{ 10, 0 } };
    try expectNear(.{ 0, 1 }, miter(&repeated, 0));
    try expectNear(.{ 0, 1 }, miter(&repeated, 1));
    try expectNear(.{ 0, 0 }, miter(&[_][2]f32{.{ 5, 5 }}, 0));
}
