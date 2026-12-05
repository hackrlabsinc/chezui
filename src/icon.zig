//! Stroked line icons, such as Lucide's: SVG drawn on a 24-unit grid with round
//! caps and joins. Shapes are flattened to line segments and drawn by distance,
//! so every size stays sharp without an SVG library.
const std = @import("std");

pub const Icon = struct {
    /// The SVG source. Its identity also keys a renderer's texture cache.
    svg: []const u8,
    /// Flipped left to right, such as a play icon turned to play backwards.
    mirror: bool = false,

    /// The icon flipped left to right.
    pub fn mirrored(self: Icon) Icon {
        var result = self;
        result.mirror = !self.mirror;
        return result;
    }

    /// Lucide's icons, under the ISC license in `icons/lucide/LICENSE`. Only the
    /// icons an app refers to are compiled into it.
    pub const lucide = @import("icons/lucide.zig");

    /// Coverage from 0 to 255, `size` by `size` pixels.
    pub fn rasterize(self: Icon, allocator: std.mem.Allocator, size: u32) ![]u8 {
        var segments: std.ArrayList(Segment) = .empty;
        defer segments.deinit(allocator);
        try parse(allocator, self.svg, &segments);
        if (self.mirror) for (segments.items) |*segment| {
            segment.a[0] = grid - segment.a[0];
            segment.b[0] = grid - segment.b[0];
        };
        const scale = @as(f32, @floatFromInt(size)) / grid;
        const half = stroke_width / 2;
        // Squared distance from each pixel to the nearest segment. Each segment only
        // visits the pixels its stroke can reach, so the cost follows the strokes'
        // length rather than every pixel times every segment.
        const nearest = try allocator.alloc(f32, size * size);
        defer allocator.free(nearest);
        @memset(nearest, std.math.inf(f32));
        const reach = half + 1 / scale;
        const last: f32 = @floatFromInt(size - 1);
        for (segments.items) |segment| {
            const x0: usize = @intFromFloat(std.math.clamp(@floor((@min(segment.a[0], segment.b[0]) - reach) * scale), 0, last));
            const x1: usize = @intFromFloat(std.math.clamp(@ceil((@max(segment.a[0], segment.b[0]) + reach) * scale), 0, last));
            const y0: usize = @intFromFloat(std.math.clamp(@floor((@min(segment.a[1], segment.b[1]) - reach) * scale), 0, last));
            const y1: usize = @intFromFloat(std.math.clamp(@ceil((@max(segment.a[1], segment.b[1]) + reach) * scale), 0, last));
            for (y0..y1 + 1) |py| {
                const y = (@as(f32, @floatFromInt(py)) + 0.5) / scale;
                const row = nearest[py * size ..][0..size];
                for (x0..x1 + 1) |px| {
                    const x = (@as(f32, @floatFromInt(px)) + 0.5) / scale;
                    row[px] = @min(row[px], segment.distanceSquared(x, y));
                }
            }
        }
        const pixels = try allocator.alloc(u8, size * size);
        for (nearest, pixels) |d2, *pixel| {
            if (d2 == std.math.inf(f32)) {
                pixel.* = 0;
                continue;
            }
            // Antialias across one pixel at the stroke's edge.
            const coverage = std.math.clamp((half - @sqrt(d2)) * scale + 0.5, 0, 1);
            pixel.* = @intFromFloat(@round(coverage * 255));
        }
        return pixels;
    }
};

const grid = 24;
const stroke_width = 2;

const Point = [2]f32;

const Segment = struct {
    a: Point,
    b: Point,

    fn distanceSquared(self: Segment, x: f32, y: f32) f32 {
        const dx = self.b[0] - self.a[0];
        const dy = self.b[1] - self.a[1];
        const length = dx * dx + dy * dy;
        const t = if (length == 0) 0 else std.math.clamp(((x - self.a[0]) * dx + (y - self.a[1]) * dy) / length, 0, 1);
        const nx = self.a[0] + t * dx - x;
        const ny = self.a[1] + t * dy - y;
        return nx * nx + ny * ny;
    }
};

/// Collects line segments from an SVG's shapes: path, rect, circle, ellipse,
/// line, polyline, and polygon. Strokes only; fills are ignored.
fn parse(allocator: std.mem.Allocator, svg: []const u8, out: *std.ArrayList(Segment)) !void {
    var lines = Lines{ .allocator = allocator, .out = out };
    var rest = svg;
    while (std.mem.indexOfScalar(u8, rest, '<')) |open| {
        const close = std.mem.indexOfScalarPos(u8, rest, open, '>') orelse return error.InvalidSvg;
        const tag = rest[open + 1 .. close];
        rest = rest[close + 1 ..];
        const name_end = std.mem.indexOfAny(u8, tag, " \t\r\n/") orelse tag.len;
        const name = tag[0..name_end];
        const attrs = Attributes{ .text = tag[name_end..] };
        if (std.mem.eql(u8, name, "path")) {
            try path(&lines, attrs.get("d") orelse continue);
        } else if (std.mem.eql(u8, name, "rect")) {
            const x = attrs.number("x");
            const y = attrs.number("y");
            const w = attrs.number("width");
            const h = attrs.number("height");
            var rx = attrs.get("rx");
            var ry = attrs.get("ry");
            if (rx == null) rx = ry;
            if (ry == null) ry = rx;
            const rx_value = @min(if (rx) |v| parseNumber(v) else 0, w / 2);
            const ry_value = @min(if (ry) |v| parseNumber(v) else 0, h / 2);
            try roundedRect(&lines, x, y, w, h, rx_value, ry_value);
        } else if (std.mem.eql(u8, name, "circle")) {
            const r = attrs.number("r");
            try ellipse(&lines, attrs.number("cx"), attrs.number("cy"), r, r);
        } else if (std.mem.eql(u8, name, "ellipse")) {
            try ellipse(&lines, attrs.number("cx"), attrs.number("cy"), attrs.number("rx"), attrs.number("ry"));
        } else if (std.mem.eql(u8, name, "line")) {
            try lines.add(.{ attrs.number("x1"), attrs.number("y1") }, .{ attrs.number("x2"), attrs.number("y2") });
        } else if (std.mem.eql(u8, name, "polyline") or std.mem.eql(u8, name, "polygon")) {
            var numbers = Numbers{ .text = attrs.get("points") orelse continue };
            const first: Point = .{ numbers.next() orelse continue, numbers.next() orelse continue };
            var last = first;
            while (numbers.next()) |x| {
                const point: Point = .{ x, numbers.next() orelse break };
                try lines.add(last, point);
                last = point;
            }
            if (name[4] == 'g') try lines.add(last, first);
        }
    }
}

const Lines = struct {
    allocator: std.mem.Allocator,
    out: *std.ArrayList(Segment),

    fn add(self: *Lines, a: Point, b: Point) !void {
        try self.out.append(self.allocator, .{ .a = a, .b = b });
    }

    /// An elliptical arc around (cx, cy) from angle `start` through `sweep` radians.
    fn arc(self: *Lines, cx: f32, cy: f32, rx: f32, ry: f32, rotation: f32, start: f32, sweep: f32) !void {
        const steps: usize = @intFromFloat(@max(2, @ceil(@abs(sweep) / (std.math.pi / 24.0))));
        const cos_r = @cos(rotation);
        const sin_r = @sin(rotation);
        var last: Point = undefined;
        for (0..steps + 1) |i| {
            const angle = start + sweep * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(steps));
            const ex = rx * @cos(angle);
            const ey = ry * @sin(angle);
            const point: Point = .{ cx + ex * cos_r - ey * sin_r, cy + ex * sin_r + ey * cos_r };
            if (i > 0) try self.add(last, point);
            last = point;
        }
    }
};

fn ellipse(lines: *Lines, cx: f32, cy: f32, rx: f32, ry: f32) !void {
    try lines.arc(cx, cy, rx, ry, 0, 0, 2 * std.math.pi);
}

fn roundedRect(lines: *Lines, x: f32, y: f32, w: f32, h: f32, rx: f32, ry: f32) !void {
    const pi: f32 = std.math.pi;
    try lines.add(.{ x + rx, y }, .{ x + w - rx, y });
    try lines.add(.{ x + w, y + ry }, .{ x + w, y + h - ry });
    try lines.add(.{ x + w - rx, y + h }, .{ x + rx, y + h });
    try lines.add(.{ x, y + h - ry }, .{ x, y + ry });
    if (rx <= 0 or ry <= 0) return;
    try lines.arc(x + w - rx, y + ry, rx, ry, 0, -pi / 2, pi / 2);
    try lines.arc(x + w - rx, y + h - ry, rx, ry, 0, 0, pi / 2);
    try lines.arc(x + rx, y + h - ry, rx, ry, 0, pi / 2, pi / 2);
    try lines.arc(x + rx, y + ry, rx, ry, 0, pi, pi / 2);
}

/// Flattens SVG path data: every command, absolute or relative.
fn path(lines: *Lines, d: []const u8) !void {
    var numbers = Numbers{ .text = d };
    var current: Point = .{ 0, 0 };
    var start: Point = .{ 0, 0 };
    // The last control point, reflected by the smooth curve commands S and T.
    var control: Point = .{ 0, 0 };
    var command: u8 = 'M';
    // S and T reflect the previous curve's control point only after a curve.
    var previous: u8 = 'M';
    while (true) : (previous = std.ascii.toUpper(command)) {
        if (numbers.command()) |c| {
            command = c;
        } else if (!numbers.hasNumber()) {
            break;
        }
        const relative = std.ascii.isLower(command);
        const origin: Point = if (relative) current else .{ 0, 0 };
        switch (std.ascii.toUpper(command)) {
            'Z' => {
                try lines.add(current, start);
                current = start;
                control = current;
                continue;
            },
            'M' => {
                current = try numbers.point(origin);
                start = current;
                control = current;
                // Further pairs after a move are lines.
                command = if (relative) 'l' else 'L';
            },
            'L' => {
                const to = try numbers.point(origin);
                try lines.add(current, to);
                current = to;
                control = current;
            },
            'H' => {
                const to: Point = .{ (try numbers.require()) + origin[0], current[1] };
                try lines.add(current, to);
                current = to;
                control = current;
            },
            'V' => {
                const to: Point = .{ current[0], (try numbers.require()) + origin[1] };
                try lines.add(current, to);
                current = to;
                control = current;
            },
            'C', 'S' => {
                const smooth = std.ascii.toUpper(command) == 'S';
                const reflects = smooth and (previous == 'C' or previous == 'S');
                const c1: Point = if (!smooth) try numbers.point(origin) else if (reflects) reflect(control, current) else current;
                const c2 = try numbers.point(origin);
                const to = try numbers.point(origin);
                try cubic(lines, current, c1, c2, to);
                control = c2;
                current = to;
            },
            'Q', 'T' => {
                const smooth = std.ascii.toUpper(command) == 'T';
                const reflects = smooth and (previous == 'Q' or previous == 'T');
                const c1: Point = if (!smooth) try numbers.point(origin) else if (reflects) reflect(control, current) else current;
                const to = try numbers.point(origin);
                try cubic(lines, current, lerp(current, c1, 2.0 / 3.0), lerp(to, c1, 2.0 / 3.0), to);
                control = c1;
                current = to;
            },
            'A' => {
                const rx = try numbers.require();
                const ry = try numbers.require();
                const rotation = try numbers.require();
                const large = (try numbers.flag()) != 0;
                const sweep = (try numbers.flag()) != 0;
                const to = try numbers.point(origin);
                try arcTo(lines, current, to, rx, ry, rotation, large, sweep);
                current = to;
                control = current;
            },
            else => return error.InvalidSvg,
        }
    }
}

fn reflect(control: Point, around: Point) Point {
    return .{ 2 * around[0] - control[0], 2 * around[1] - control[1] };
}

fn lerp(a: Point, b: Point, t: f32) Point {
    return .{ a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t };
}

fn cubic(lines: *Lines, p0: Point, p1: Point, p2: Point, p3: Point) !void {
    const steps = 16;
    var last = p0;
    for (1..steps + 1) |i| {
        const t = @as(f32, @floatFromInt(i)) / steps;
        const u = 1 - t;
        const point: Point = .{
            u * u * u * p0[0] + 3 * u * u * t * p1[0] + 3 * u * t * t * p2[0] + t * t * t * p3[0],
            u * u * u * p0[1] + 3 * u * u * t * p1[1] + 3 * u * t * t * p2[1] + t * t * t * p3[1],
        };
        try lines.add(last, point);
        last = point;
    }
}

/// An SVG endpoint arc, converted to its center form (SVG 1.1, appendix F.6).
fn arcTo(lines: *Lines, from: Point, to: Point, rx_in: f32, ry_in: f32, degrees: f32, large: bool, sweep: bool) !void {
    var rx = @abs(rx_in);
    var ry = @abs(ry_in);
    if (rx == 0 or ry == 0 or (from[0] == to[0] and from[1] == to[1])) return lines.add(from, to);
    const phi = degrees * std.math.pi / 180;
    const cos_p = @cos(phi);
    const sin_p = @sin(phi);
    const mx = (from[0] - to[0]) / 2;
    const my = (from[1] - to[1]) / 2;
    const x1 = cos_p * mx + sin_p * my;
    const y1 = -sin_p * mx + cos_p * my;
    // Radii too small to reach are scaled up just enough.
    const lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry);
    if (lambda > 1) {
        rx *= @sqrt(lambda);
        ry *= @sqrt(lambda);
    }
    const numerator = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1;
    const denominator = rx * rx * y1 * y1 + ry * ry * x1 * x1;
    var k = @sqrt(@max(0, numerator / denominator));
    if (large == sweep) k = -k;
    const cx1 = k * rx * y1 / ry;
    const cy1 = -k * ry * x1 / rx;
    const cx = cos_p * cx1 - sin_p * cy1 + (from[0] + to[0]) / 2;
    const cy = sin_p * cx1 + cos_p * cy1 + (from[1] + to[1]) / 2;
    const start = std.math.atan2((y1 - cy1) / ry, (x1 - cx1) / rx);
    const end = std.math.atan2((-y1 - cy1) / ry, (-x1 - cx1) / rx);
    var delta = end - start;
    if (sweep and delta < 0) delta += 2 * std.math.pi;
    if (!sweep and delta > 0) delta -= 2 * std.math.pi;
    try lines.arc(cx, cy, rx, ry, phi, start, delta);
}

/// Numbers and commands in path data, which may run together as in "3.008-1.728".
const Numbers = struct {
    text: []const u8,
    i: usize = 0,

    fn skip(self: *Numbers) void {
        while (self.i < self.text.len and (std.ascii.isWhitespace(self.text[self.i]) or self.text[self.i] == ',')) self.i += 1;
    }

    fn command(self: *Numbers) ?u8 {
        self.skip();
        if (self.i >= self.text.len or !std.ascii.isAlphabetic(self.text[self.i])) return null;
        self.i += 1;
        return self.text[self.i - 1];
    }

    fn hasNumber(self: *Numbers) bool {
        self.skip();
        return self.i < self.text.len and !std.ascii.isAlphabetic(self.text[self.i]);
    }

    fn next(self: *Numbers) ?f32 {
        self.skip();
        const begin = self.i;
        var seen_dot = false;
        var seen_exponent = false;
        while (self.i < self.text.len) : (self.i += 1) {
            const ch = self.text[self.i];
            const is_sign = ch == '-' or ch == '+';
            if (is_sign and self.i != begin and !(seen_exponent and (self.text[self.i - 1] == 'e' or self.text[self.i - 1] == 'E'))) break;
            if (ch == '.') {
                if (seen_dot or seen_exponent) break;
                seen_dot = true;
            } else if (ch == 'e' or ch == 'E') {
                if (seen_exponent) break;
                seen_exponent = true;
            } else if (!is_sign and !std.ascii.isDigit(ch)) break;
        }
        if (self.i == begin) return null;
        return std.fmt.parseFloat(f32, self.text[begin..self.i]) catch null;
    }

    fn require(self: *Numbers) !f32 {
        return self.next() orelse error.InvalidSvg;
    }

    fn point(self: *Numbers, origin: Point) !Point {
        const x = try self.require();
        const y = try self.require();
        return .{ origin[0] + x, origin[1] + y };
    }

    /// Arc flags are single digits and may run together, as in "a2 2 0 011 1".
    fn flag(self: *Numbers) !u1 {
        self.skip();
        if (self.i >= self.text.len) return error.InvalidSvg;
        const ch = self.text[self.i];
        if (ch != '0' and ch != '1') return error.InvalidSvg;
        self.i += 1;
        return @intFromBool(ch == '1');
    }
};

const Attributes = struct {
    text: []const u8,

    fn get(self: Attributes, name: []const u8) ?[]const u8 {
        var i: usize = 0;
        while (std.mem.indexOfPos(u8, self.text, i, name)) |at| {
            i = at + name.len;
            const boundary = at == 0 or std.ascii.isWhitespace(self.text[at - 1]);
            if (!boundary or i + 1 >= self.text.len or self.text[i] != '=' or self.text[i + 1] != '"') continue;
            const end = std.mem.indexOfScalarPos(u8, self.text, i + 2, '"') orelse return null;
            return self.text[i + 2 .. end];
        }
        return null;
    }

    fn number(self: Attributes, name: []const u8) f32 {
        return parseNumber(self.get(name) orelse return 0);
    }
};

fn parseNumber(text: []const u8) f32 {
    return std.fmt.parseFloat(f32, std.mem.trim(u8, text, " ")) catch 0;
}

fn coverageAt(pixels: []const u8, size: u32, x: f32, y: f32) u8 {
    const scale = @as(f32, @floatFromInt(size)) / grid;
    const px: usize = @intFromFloat(x * scale);
    const py: usize = @intFromFloat(y * scale);
    return pixels[py * size + px];
}

test "every Lucide icon draws" {
    const allocator = std.testing.allocator;
    for (Icon.lucide.all) |entry| {
        const pixels = entry.icon.rasterize(allocator, 16) catch |err| {
            std.debug.print("Lucide icon {s} failed: {t}\n", .{ entry.name, err });
            return err;
        };
        defer allocator.free(pixels);
        var ink: usize = 0;
        for (pixels) |p| ink += @intFromBool(p > 0);
        if (ink == 0) {
            std.debug.print("Lucide icon {s} drew nothing\n", .{entry.name});
            return error.EmptyIcon;
        }
    }
}

test "a mirrored icon is its original flipped left to right" {
    const allocator = std.testing.allocator;
    const play = try Icon.lucide.play.rasterize(allocator, 24);
    defer allocator.free(play);
    const back = try Icon.lucide.play.mirrored().rasterize(allocator, 24);
    defer allocator.free(back);
    for (0..24) |y| for (0..24) |x| {
        try std.testing.expectEqual(play[y * 24 + x], back[y * 24 + 23 - x]);
    };
    try std.testing.expect(!Icon.lucide.play.mirrored().mirrored().mirror);
}

test "path numbers run together and arc flags pack" {
    var numbers = Numbers{ .text = "3.008-1.728.5e1 011" };
    try std.testing.expectEqual(@as(f32, 3.008), numbers.next().?);
    try std.testing.expectEqual(@as(f32, -1.728), numbers.next().?);
    try std.testing.expectEqual(@as(f32, 5), numbers.next().?);
    try std.testing.expectEqual(@as(u1, 0), try numbers.flag());
    try std.testing.expectEqual(@as(u1, 1), try numbers.flag());
    try std.testing.expectEqual(@as(u1, 1), try numbers.flag());
}

test "attributes match whole names" {
    const attrs = Attributes{ .text = " rx=\"1\" x=\"14\" y=\"3\"" };
    try std.testing.expectEqual(@as(f32, 14), attrs.number("x"));
    try std.testing.expectEqual(@as(f32, 1), attrs.number("rx"));
    try std.testing.expectEqual(@as(f32, 0), attrs.number("width"));
}

test "icons stroke their shapes and leave the rest clear" {
    const allocator = std.testing.allocator;
    const plus = try Icon.lucide.plus.rasterize(allocator, 24);
    defer allocator.free(plus);
    try std.testing.expectEqual(@as(u8, 255), coverageAt(plus, 24, 12, 12));
    try std.testing.expectEqual(@as(u8, 255), coverageAt(plus, 24, 6, 12));
    try std.testing.expectEqual(@as(u8, 0), coverageAt(plus, 24, 6, 6));
    // Round caps reach one unit past each end, and no further.
    try std.testing.expect(coverageAt(plus, 24, 4.5, 12) > 0);
    try std.testing.expectEqual(@as(u8, 0), coverageAt(plus, 24, 3, 12));

    const pause = try Icon.lucide.pause.rasterize(allocator, 48);
    defer allocator.free(pause);
    // The bars' outlines are drawn; their middles are hollow.
    try std.testing.expectEqual(@as(u8, 255), coverageAt(pause, 48, 5, 12));
    try std.testing.expectEqual(@as(u8, 0), coverageAt(pause, 48, 7.5, 12));

    const play = try Icon.lucide.play.rasterize(allocator, 48);
    defer allocator.free(play);
    // The triangle's left side, and its empty middle.
    try std.testing.expectEqual(@as(u8, 255), coverageAt(play, 48, 5, 12));
    try std.testing.expectEqual(@as(u8, 0), coverageAt(play, 48, 10, 12));
}
