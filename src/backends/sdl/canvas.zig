const std = @import("std");
const s = @import("sdl");
const ui = @import("chezui");
const Rect = ui.Rect;
const ShapeShader = @import("shape_shader.zig").ShapeShader;
const IconCache = @import("icons.zig").IconCache;

/// Draws ChezUI controls with an SDL renderer. Shapes use the GPU signed-distance
/// shader when available and fall back to SDL's default renderer otherwise.
/// Coordinates are logical pixels; `density` maps them to output pixels.
pub const Canvas = struct {
    renderer: *s.SDL_Renderer,
    engine: *s.TTF_TextEngine,
    font: *s.TTF_Font,
    density: f32,
    shader: ?ShapeShader,
    opacity: f32 = 1,
    /// Scale about (origin_x, origin_y), then translate by (dx, dy), in logical pixels.
    scale: f32 = 1,
    origin_x: f32 = 0,
    origin_y: f32 = 0,
    dx: f32 = 0,
    dy: f32 = 0,
    clip: ?Rect = null,
    icons: ?*IconCache = null,
    /// Where the window's top left is in the canvas's coordinates. Apps that
    /// spread one coordinate space over several windows set this per window,
    /// so every window's controls keep their own coordinates.
    shift_x: f32 = 0,
    shift_y: f32 = 0,

    pub fn color(c: Canvas, rgb: u24) void {
        _ = s.SDL_SetRenderDrawColor(c.renderer, @truncate(rgb >> 16), @truncate(rgb >> 8), @truncate(rgb), @intFromFloat(255 * std.math.clamp(c.opacity, 0, 1)));
    }

    pub fn point(c: Canvas, x: f32, y: f32) [2]f32 {
        return .{ c.origin_x + (x - c.origin_x) * c.scale + c.dx - c.shift_x, c.origin_y + (y - c.origin_y) * c.scale + c.dy - c.shift_y };
    }

    pub fn rect(c: Canvas, r: Rect) s.SDL_FRect {
        const p = c.point(@floatFromInt(r.x), @floatFromInt(r.y));
        return .{ .x = p[0], .y = p[1], .w = @as(f32, @floatFromInt(r.w)) * c.scale, .h = @as(f32, @floatFromInt(r.h)) * c.scale };
    }

    /// A copy whose drawing follows a popup's presence, anchored at `origin`.
    pub fn present(c: Canvas, p: ui.Presence, origin_x: i32, origin_y: i32) Canvas {
        var out = c;
        out.opacity *= p.opacity;
        out.scale = p.scale;
        out.origin_x = @floatFromInt(origin_x);
        out.origin_y = @floatFromInt(origin_y);
        out.dx = p.dx;
        out.dy = p.dy;
        return out;
    }

    /// Restrict drawing to `r` until `unclip`. Clips nest by intersection.
    pub fn clipTo(c: Canvas, r: Rect) Canvas {
        var out = c;
        var bounds = r;
        if (c.clip) |outer| {
            const x0 = @max(outer.x, r.x);
            const y0 = @max(outer.y, r.y);
            const x1 = @min(outer.x + outer.w, r.x + r.w);
            const y1 = @min(outer.y + outer.h, r.y + r.h);
            bounds = .{ .x = x0, .y = y0, .w = @max(0, x1 - x0), .h = @max(0, y1 - y0) };
        }
        out.clip = bounds;
        out.applyClip(1);
        return out;
    }

    pub fn unclip(c: Canvas, outer: Canvas) void {
        _ = c;
        if (outer.clip != null) outer.applyClip(1) else _ = s.SDL_SetRenderClipRect(outer.renderer, null);
    }

    /// SDL stores clip rectangles in the current render scale's units.
    pub fn applyClip(c: Canvas, units: f32) void {
        const r = c.clip orelse return;
        var clip = clipRect(r, c.shift_x, c.shift_y, units);
        _ = s.SDL_SetRenderClipRect(c.renderer, &clip);
    }

    /// `r` in the window, `units` to a logical pixel.
    fn clipRect(r: Rect, shift_x: f32, shift_y: f32, units: f32) s.SDL_Rect {
        return .{
            .x = @intFromFloat(@floor((@as(f32, @floatFromInt(r.x)) - shift_x) * units)),
            .y = @intFromFloat(@floor((@as(f32, @floatFromInt(r.y)) - shift_y) * units)),
            .w = @intFromFloat(@ceil(@as(f32, @floatFromInt(r.w)) * units)),
            .h = @intFromFloat(@ceil(@as(f32, @floatFromInt(r.h)) * units)),
        };
    }

    pub fn fill(c: Canvas, r: Rect, rgb: u24) void {
        c.color(rgb);
        _ = s.SDL_RenderFillRect(c.renderer, &c.rect(r));
    }

    pub fn pill(c: Canvas, r: Rect, rgb: u24) void {
        c.rounded(r, @divTrunc(@min(r.w, r.h), 2), rgb);
    }
    pub fn checkmark(c: Canvas, r: Rect, p: f32, rgb: u24) void {
        if (c.shader) |shader| if (shader.shape(c.renderer, c.rect(r), 0, rgb, c.density, 0, c.opacity, p, 0)) return;
        const b = c.rect(r);
        const x = b.x + b.w * 0.22;
        const y = b.y + b.h * 0.52;
        const mx = b.x + b.w * 0.42;
        const my = b.y + b.h * 0.70;
        const f = @min(1, p * 3);
        c.color(rgb);
        _ = s.SDL_RenderLine(c.renderer, x, y, x + (mx - x) * f, y + (my - y) * f);
        if (p > 1.0 / 3.0) {
            const t = (p - 1.0 / 3.0) * 1.5;
            _ = s.SDL_RenderLine(c.renderer, mx, my, mx + b.w * 0.37 * t, my - b.h * 0.39 * t);
        }
    }

    /// A round-capped ring segment covering 80% of a turn, starting at `turn` (0..1) clockwise from 3 o'clock.
    pub fn arc(c: Canvas, r: Rect, turn: f32, rgb: u24) void {
        if (c.shader) |shader| if (shader.shape(c.renderer, c.rect(r), 0, rgb, c.density, 0, c.opacity, 0, 1 + (turn - @floor(turn)) * 0.999)) return;
        const b = c.rect(r);
        const radius = @min(b.w, b.h) * 0.375;
        c.color(rgb);
        for (0..48) |i| {
            const a = (turn + 0.8 * @as(f32, @floatFromInt(i)) / 47) * 2 * std.math.pi;
            const x = b.x + b.w / 2 + @cos(a) * radius;
            const y = b.y + b.h / 2 + @sin(a) * radius;
            _ = s.SDL_RenderFillRect(c.renderer, &.{ .x = x - 1, .y = y - 1, .w = 2, .h = 2 });
        }
    }

    /// Draws a texture stretched to `r`, following the canvas's opacity, transform, and clip.
    /// Draws `icon` in `color`, filling the square `r`.
    pub fn icon(c: Canvas, glyph: ui.Icon, r: Rect, rgb: u24) void {
        const cache = c.icons orelse return;
        const box = c.rect(r);
        const size: u32 = @intFromFloat(@max(1, @round(@min(box.w, box.h) * c.density)));
        const texture = cache.get(glyph, size) orelse return;
        _ = s.SDL_SetTextureColorMod(texture, @truncate(rgb >> 16), @truncate(rgb >> 8), @truncate(rgb));
        c.image(texture, r);
    }

    pub fn image(c: Canvas, texture: *s.SDL_Texture, r: Rect) void {
        _ = s.SDL_SetTextureAlphaModFloat(texture, std.math.clamp(c.opacity, 0, 1));
        _ = s.SDL_RenderTexture(c.renderer, texture, null, &c.rect(r));
    }

    pub fn rounded(c: Canvas, r: Rect, radius_px: i32, rgb: u24) void {
        const radius: f32 = @as(f32, @floatFromInt(radius_px)) * c.scale;
        const box = c.rect(r);
        if (c.shader) |shader| {
            if (shader.paint(c.renderer, box, radius, rgb, c.density, 0, c.opacity)) return;
        }
        const h = box.h;
        const rows: usize = @intFromFloat(@ceil(h * c.density));
        c.color(rgb);
        for (0..rows) |row| {
            const y = (@as(f32, @floatFromInt(row)) + 0.5) / c.density;
            const dy = @max(0, radius - @min(y, h - y));
            const inset = radius - @sqrt(@max(0, radius * radius - dy * dy));
            var strip = box;
            strip.y += y - 0.5 / c.density;
            strip.x += inset;
            strip.w -= 2 * inset;
            strip.h = 1 / c.density;
            _ = s.SDL_RenderFillRect(c.renderer, &strip);
        }
    }

    /// The edge of a rounded shape, `width_px` wide inside it. Without the shader,
    /// straight edges stand in, clear of the corners.
    pub fn outline(c: Canvas, r: Rect, radius_px: i32, width_px: i32, rgb: u24) void {
        const radius: f32 = @as(f32, @floatFromInt(radius_px)) * c.scale;
        const width: f32 = @as(f32, @floatFromInt(width_px)) * c.scale * c.density;
        if (c.shader) |shader| if (shader.shape(c.renderer, c.rect(r), radius, rgb, c.density, 0, c.opacity, -width, 0)) return;
        const w = width_px;
        c.fill(.{ .x = r.x + radius_px, .y = r.y, .w = r.w - 2 * radius_px, .h = w }, rgb);
        c.fill(.{ .x = r.x + radius_px, .y = r.y + r.h - w, .w = r.w - 2 * radius_px, .h = w }, rgb);
        c.fill(.{ .x = r.x, .y = r.y + radius_px, .w = w, .h = r.h - 2 * radius_px }, rgb);
        c.fill(.{ .x = r.x + r.w - w, .y = r.y + radius_px, .w = w, .h = r.h - 2 * radius_px }, rgb);
    }

    /// An anti-aliased line through `points`, `width` pixels wide, with mitred
    /// joins. Its edges fade out across one device pixel.
    /// Triangles, each three of `points` in turn, with each corner's color in
    /// `colors` blended smoothly across: hue discs and gradients.
    pub fn shaded(c: Canvas, points: []const [2]f32, colors: []const u24) void {
        if (c.opacity <= 0) return;
        const alpha = std.math.clamp(c.opacity, 0, 1);
        var start: usize = 0;
        while (start + 3 <= @min(points.len, colors.len)) {
            const end = start + @min(batch * 3, (@min(points.len, colors.len) - start) / 3 * 3);
            var vertices: [batch * 3]s.SDL_Vertex = undefined;
            for (start..end, 0..) |i, k| {
                const p = c.point(points[i][0], points[i][1]);
                vertices[k] = .{ .position = .{ .x = p[0], .y = p[1] }, .color = fcolor(colors[i], alpha) };
            }
            _ = s.SDL_RenderGeometry(c.renderer, null, &vertices, @intCast(end - start), null, 0);
            start = end;
        }
    }

    pub fn polyline(c: Canvas, points: []const [2]f32, width: f32, rgb: u24) void {
        if (points.len < 2 or c.opacity <= 0) return;
        const feather = 1 / c.density;
        const thickness = width * c.scale;
        // Lines thinner than a device pixel keep that width and grow fainter instead.
        const alpha = std.math.clamp(c.opacity, 0, 1) * @min(1, thickness / feather);
        const inner = @max(0, thickness - feather) / 2;
        const outer = @max(thickness, feather) / 2 + feather / 2;
        const solid = fcolor(rgb, alpha);
        const clear = fcolor(rgb, 0);
        // Batches overlap by a point, so the line carries on unbroken.
        var start: usize = 0;
        while (start + 1 < points.len) {
            const end = @min(points.len, start + batch);
            var vertices: [batch * 4]s.SDL_Vertex = undefined;
            var indices: [(batch - 1) * 18]c_int = undefined;
            for (start..end, 0..) |i, k| {
                const p = c.point(points[i][0], points[i][1]);
                const m = ui.stroke.miter(points, i);
                // Across the line: clear edge, solid core, solid core, clear edge.
                const reach = [4]f32{ -outer, -inner, inner, outer };
                for (reach, 0..) |r, side| vertices[k * 4 + side] = .{
                    .position = .{ .x = p[0] + m[0] * r, .y = p[1] + m[1] * r },
                    .color = if (side == 0 or side == 3) clear else solid,
                };
            }
            var n: usize = 0;
            for (0..end - start - 1) |k| for (0..3) |band| {
                const a: c_int = @intCast(k * 4 + band);
                const b = a + 4;
                for ([6]c_int{ a, a + 1, b, a + 1, b + 1, b }) |index| {
                    indices[n] = index;
                    n += 1;
                }
            };
            _ = s.SDL_RenderGeometry(c.renderer, null, &vertices, @intCast((end - start) * 4), &indices, @intCast(n));
            start = end - 1;
        }
    }

    /// Fills between the line through `points` and the height `base`, like the
    /// area under a chart's line. Its edges are hard; draw a `polyline` over
    /// the top one to smooth it.
    pub fn fillUnder(c: Canvas, points: []const [2]f32, base: f32, rgb: u24) void {
        if (points.len < 2 or c.opacity <= 0) return;
        const color_value = fcolor(rgb, std.math.clamp(c.opacity, 0, 1));
        var start: usize = 0;
        while (start + 1 < points.len) {
            const end = @min(points.len, start + batch);
            var vertices: [batch * 2]s.SDL_Vertex = undefined;
            var indices: [(batch - 1) * 6]c_int = undefined;
            for (start..end, 0..) |i, k| {
                const top = c.point(points[i][0], points[i][1]);
                const bottom = c.point(points[i][0], base);
                vertices[k * 2] = .{ .position = .{ .x = top[0], .y = top[1] }, .color = color_value };
                vertices[k * 2 + 1] = .{ .position = .{ .x = bottom[0], .y = bottom[1] }, .color = color_value };
            }
            var n: usize = 0;
            for (0..end - start - 1) |k| {
                const a: c_int = @intCast(k * 2);
                for ([6]c_int{ a, a + 1, a + 2, a + 1, a + 3, a + 2 }) |index| {
                    indices[n] = index;
                    n += 1;
                }
            }
            _ = s.SDL_RenderGeometry(c.renderer, null, &vertices, @intCast((end - start) * 2), &indices, @intCast(n));
            start = end - 1;
        }
    }

    /// Many outlined dots at once: each a disc of `radius` pixels filled with
    /// `fill_rgb`, inside an outline `edge` pixels wide in `outline_rgb`.
    /// They go to the GPU in a few large batches, so thousands cost little more
    /// than one.
    pub fn dots(c: Canvas, centers: []const [2]f32, radius: f32, edge: f32, fill_rgb: u24, outline_rgb: u24) void {
        if (centers.len == 0 or c.opacity <= 0) return;
        const feather = 1 / c.density;
        const r = radius * c.scale;
        const rings = ui.stroke.dotRings(r, edge * c.scale, feather);
        const sides = ui.stroke.dotSides(r * c.density);
        const alpha = std.math.clamp(c.opacity, 0, 1);
        // Center, then each ring's color, from the inside out.
        const colors = [_]s.SDL_FColor{ fcolor(fill_rgb, alpha), fcolor(fill_rgb, alpha), fcolor(outline_rgb, alpha), fcolor(outline_rgb, alpha), fcolor(outline_rgb, 0) };
        // Unit directions around the circle, shared by every dot.
        var around: [32][2]f32 = undefined;
        for (around[0..sides], 0..) |*d, i| {
            const angle = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(sides)) * 2 * std.math.pi;
            d.* = .{ @cos(angle), @sin(angle) };
        }
        const per_dot = 1 + rings.len * sides;
        const dots_per_batch = 24;
        var vertices: [dots_per_batch * (1 + 4 * 32)]s.SDL_Vertex = undefined;
        var indices: [dots_per_batch * 32 * (3 + 3 * 6)]c_int = undefined;
        var start: usize = 0;
        while (start < centers.len) {
            const end = @min(centers.len, start + dots_per_batch);
            var nv: usize = 0;
            var ni: usize = 0;
            for (centers[start..end]) |middle| {
                const p = c.point(middle[0], middle[1]);
                const base: c_int = @intCast(nv);
                vertices[nv] = .{ .position = .{ .x = p[0], .y = p[1] }, .color = colors[0] };
                nv += 1;
                for (rings, 0..) |radius_k, k| for (around[0..sides]) |d| {
                    vertices[nv] = .{ .position = .{ .x = p[0] + d[0] * radius_k, .y = p[1] + d[1] * radius_k }, .color = colors[k + 1] };
                    nv += 1;
                };
                const n: c_int = @intCast(sides);
                for (0..sides) |side| {
                    const i: c_int = @intCast(side);
                    const next = @mod(i + 1, n);
                    // The center fans out to the first ring.
                    for ([3]c_int{ base, base + 1 + i, base + 1 + next }) |index| {
                        indices[ni] = index;
                        ni += 1;
                    }
                    // Each ring joins the next with two triangles per side.
                    for (0..rings.len - 1) |k| {
                        const inner = base + 1 + @as(c_int, @intCast(k)) * n;
                        const outer = inner + n;
                        for ([6]c_int{ inner + i, outer + i, outer + next, inner + i, outer + next, inner + next }) |index| {
                            indices[ni] = index;
                            ni += 1;
                        }
                    }
                }
            }
            std.debug.assert(nv <= vertices.len and nv == (end - start) * per_dot);
            _ = s.SDL_RenderGeometry(c.renderer, null, &vertices, @intCast(nv), &indices, @intCast(ni));
            start = end;
        }
    }

    /// A circle of `width` pixels inside `r`: a faint full track, then
    /// `fraction` of it clockwise from 12 o'clock in `rgb`.
    pub fn ring(c: Canvas, r: Rect, fraction: f32, width: f32, track_rgb: u24, rgb: u24) void {
        const size: f32 = @floatFromInt(@min(r.w, r.h));
        const radius = (size - width) / 2;
        const cx = @as(f32, @floatFromInt(r.x)) + @as(f32, @floatFromInt(r.w)) / 2;
        const cy = @as(f32, @floatFromInt(r.y)) + @as(f32, @floatFromInt(r.h)) / 2;
        var points: [192][2]f32 = undefined;
        c.polyline(ui.stroke.arc(&points, cx, cy, radius, 0, 1, 2), width, track_rgb);
        const filled = std.math.clamp(fraction, 0, 1);
        if (filled > 0) c.polyline(ui.stroke.arc(&points, cx, cy, radius, 0, filled, 2), width, rgb);
    }

    /// The points a `polyline` or `fillUnder` sends to the GPU at once.
    const batch = 64;

    fn fcolor(rgb: u24, alpha: f32) s.SDL_FColor {
        const r: f32 = @floatFromInt(@as(u8, @truncate(rgb >> 16)));
        const g: f32 = @floatFromInt(@as(u8, @truncate(rgb >> 8)));
        const b: f32 = @floatFromInt(@as(u8, @truncate(rgb)));
        return .{ .r = r / 255, .g = g / 255, .b = b / 255, .a = alpha };
    }

    /// A rounded shape shaded top to bottom. Raised faces catch light at the top; sunken wells at the bottom.
    pub fn gloss(c: Canvas, r: Rect, radius_px: i32, rgb: u24, amount: f32, sunken: bool) void {
        const mode = (if (sunken) @as(f32, 3) else 2) + std.math.clamp(amount, 0, 0.999);
        if (c.shader) |shader| if (shader.shape(c.renderer, c.rect(r), @as(f32, @floatFromInt(radius_px)) * c.scale, rgb, c.density, 0, c.opacity, 0, mode)) return;
        c.rounded(r, radius_px, rgb);
    }

    pub fn shadow(c: Canvas, r: Rect, radius: i32, blur: f32, offset: i32, t: ui.Theme) void {
        var bounds = c.rect(r);
        bounds.y += @as(f32, @floatFromInt(offset)) * c.scale;
        if (c.shader) |shader| _ = shader.paint(c.renderer, bounds, @as(f32, @floatFromInt(radius)) * c.scale, t.shadow_color, c.density, blur * c.scale, t.shadow_opacity * c.opacity);
    }

    /// A soft, unclipped glow used for sweeps such as the skeleton shimmer.
    pub fn glow(c: Canvas, r: Rect, blur: f32, rgb: u24, strength: f32) void {
        if (c.shader) |shader| if (shader.paint(c.renderer, c.rect(r), 0, rgb, c.density, blur, strength * c.opacity)) return;
        var faint = c;
        faint.opacity *= strength * 0.5;
        faint.fill(r, rgb);
    }

    pub fn measure(c: Canvas, label: []const u8) i32 {
        if (label.len == 0) return 0;
        _ = s.TTF_SetFontSize(c.font, 14 * c.density);
        var width: c_int = 0;
        _ = s.TTF_GetStringSize(c.font, label.ptr, label.len, &width, null);
        return @intFromFloat(@round(@as(f32, @floatFromInt(width)) / c.density));
    }
    pub fn text(c: Canvas, x: i32, y: i32, label: []const u8, rgb: u24) void {
        c.typeAt(x, y, label, rgb, 14, false);
    }

    pub fn typeAt(c: Canvas, x: i32, y: i32, label: []const u8, rgb: u24, size: f32, centered: bool) void {
        if (label.len == 0 or c.opacity <= 0) return;
        _ = s.TTF_SetFontSize(c.font, size * c.scale * c.density);
        const text_obj = s.TTF_CreateText(c.engine, c.font, label.ptr, label.len) orelse return;
        defer s.TTF_DestroyText(text_obj);
        _ = s.TTF_SetTextColor(text_obj, @truncate(rgb >> 16), @truncate(rgb >> 8), @truncate(rgb), @intFromFloat(255 * std.math.clamp(c.opacity, 0, 1)));
        var width: c_int = 0;
        var height: c_int = 0;
        _ = s.TTF_GetTextSize(text_obj, &width, &height);
        _ = s.SDL_SetRenderScale(c.renderer, 1, 1);
        c.applyClip(c.density);
        defer {
            _ = s.SDL_SetRenderScale(c.renderer, c.density, c.density);
            c.applyClip(1);
        }
        const p = c.point(@floatFromInt(x), @floatFromInt(y));
        const ox: f32 = if (centered) @as(f32, @floatFromInt(width)) / 2 else 0;
        const oy: f32 = if (centered) @as(f32, @floatFromInt(height)) / 2 else 0;
        _ = s.TTF_DrawRendererText(text_obj, @round(p[0] * c.density - ox), @round(p[1] * c.density - oy));
    }

    pub fn centerSized(c: Canvas, r: Rect, label: [:0]const u8, rgb: u24, size: f32) void {
        c.typeAt(r.x + @divFloor(r.w, 2), r.y + @divFloor(r.h, 2), label, rgb, size, true);
    }

    pub fn center(c: Canvas, r: Rect, label: [:0]const u8, rgb: u24) void {
        c.typeAt(r.x + @divFloor(r.w, 2), r.y + @divFloor(r.h, 2), label, rgb, 14, true);
    }
};

test "a shifted canvas draws and clips at its window's own coordinates" {
    var c = Canvas{ .renderer = undefined, .engine = undefined, .font = undefined, .density = 2, .shader = null, .shift_x = 32768, .shift_y = 0 };
    try std.testing.expectEqual([2]f32{ 10, 20 }, c.point(32778, 20));
    // Popups scale about their anchor, and still land in the window.
    c.scale = 0.5;
    c.origin_x = 32800;
    try std.testing.expectEqual([2]f32{ 37, 10 }, c.point(32810, 20));
    const clip = Canvas.clipRect(.{ .x = 32778, .y = 20, .w = 30, .h = 40 }, 32768, 0, 2);
    try std.testing.expect(clip.x == 20 and clip.y == 40 and clip.w == 60 and clip.h == 80);
}
