//! SDL3 backend for ChezUI: a GPU canvas, the bundled font, and window setup.
const std = @import("std");
pub const c = @import("sdl");
pub const Canvas = @import("canvas.zig").Canvas;
test {
    _ = @import("canvas.zig");
}
pub const ShapeShader = @import("shape_shader.zig").ShapeShader;
pub const IconCache = @import("icons.zig").IconCache;
const macos = @import("macos.zig");
const Rect = @import("chezui").Rect;

/// Inter, bundled under the SIL Open Font License.
pub const default_font = @embedFile("fonts/Inter.ttf");

pub const Error = error{Sdl};

/// Uploads tightly packed 8-bit RGBA pixels as a linearly filtered texture.
pub fn texture(renderer: *c.SDL_Renderer, width: i32, height: i32, rgba: []const u8) Error!*c.SDL_Texture {
    std.debug.assert(rgba.len == @as(usize, @intCast(width * height * 4)));
    const result = c.SDL_CreateTexture(renderer, c.SDL_PIXELFORMAT_RGBA32, c.SDL_TEXTUREACCESS_STATIC, width, height) orelse return fail();
    errdefer c.SDL_DestroyTexture(result);
    if (!c.SDL_UpdateTexture(result, null, rgba.ptr, width * 4)) return fail();
    _ = c.SDL_SetTextureScaleMode(result, c.SDL_SCALEMODE_LINEAR);
    _ = c.SDL_SetTextureBlendMode(result, c.SDL_BLENDMODE_BLEND);
    return result;
}

/// A color cursor for `shape`, with a 2x image that SDL uses on high-density displays.
/// Free it with `SDL_DestroyCursor`.
pub fn cursor(shape: @import("chezui").CursorShape) Error!*c.SDL_Cursor {
    const allocator = std.heap.c_allocator;
    var surfaces: [2]*c.SDL_Surface = undefined;
    var made: usize = 0;
    defer for (surfaces[0..made]) |surface| c.SDL_DestroySurface(surface);
    for ([_]u32{ 1, 2 }, 0..) |scale, i| {
        const pixels = shape.rasterize(allocator, scale) catch return error.Sdl;
        defer allocator.free(pixels);
        const w: c_int = @intCast(shape.width * scale);
        const h: c_int = @intCast(shape.height * scale);
        const view = c.SDL_CreateSurfaceFrom(w, h, c.SDL_PIXELFORMAT_RGBA32, pixels.ptr, w * 4) orelse return fail();
        defer c.SDL_DestroySurface(view);
        // Copy out of `pixels`, which is freed at the end of this iteration.
        surfaces[i] = c.SDL_DuplicateSurface(view) orelse return fail();
        made += 1;
    }
    if (!c.SDL_AddSurfaceAlternateImage(surfaces[0], surfaces[1])) return fail();
    return c.SDL_CreateColorCursor(surfaces[0], @intCast(shape.hot_x), @intCast(shape.hot_y)) orelse fail();
}

/// Logs SDL's last error message.
pub fn fail() Error {
    std.log.err("SDL: {s}", .{c.SDL_GetError()});
    return error.Sdl;
}

/// A high-density window with a renderer, the rounded-shape shader, and a text engine.
/// Prefers SDL's GPU renderer. Call `deinit` before `SDL_Quit`.
pub const Surface = struct {
    window: *c.SDL_Window,
    renderer: *c.SDL_Renderer,
    shader: ?ShapeShader,
    font: *c.TTF_Font,
    engine: *c.TTF_TextEngine,
    icons: *IconCache,
    /// The app draws under a transparent title bar and reveals the window controls.
    integrated: bool = false,

    pub const Titlebar = enum {
        /// The platform's own title bar.
        system,
        /// On macOS, the title bar blends into the app's header and the traffic
        /// lights stay hidden until `showWindowControls`. Elsewhere, `system`.
        integrated,
    };

    pub const Options = struct {
        title: [:0]const u8,
        width: i32,
        height: i32,
        min_width: i32 = 0,
        min_height: i32 = 0,
        /// A TrueType file to use instead of the bundled Inter.
        font_path: ?[*:0]const u8 = null,
        titlebar: Titlebar = .system,
    };

    /// Requires `SDL_Init(SDL_INIT_VIDEO)` and `TTF_Init()`.
    pub fn init(options: Options) Error!Surface {
        const window = c.SDL_CreateWindow(options.title, options.width, options.height, c.SDL_WINDOW_RESIZABLE | c.SDL_WINDOW_HIGH_PIXEL_DENSITY) orelse return fail();
        errdefer c.SDL_DestroyWindow(window);
        if (options.min_width > 0) _ = c.SDL_SetWindowMinimumSize(window, options.min_width, options.min_height);
        const renderer = c.SDL_CreateRenderer(window, "gpu") orelse c.SDL_CreateRenderer(window, null) orelse return fail();
        errdefer c.SDL_DestroyRenderer(renderer);
        _ = c.SDL_SetRenderDrawBlendMode(renderer, c.SDL_BLENDMODE_BLEND);
        const shader = ShapeShader.init(renderer);
        errdefer if (shader) |value| value.deinit();
        const font = (if (options.font_path) |path| c.TTF_OpenFont(path, 14) else c.TTF_OpenFontIO(c.SDL_IOFromConstMem(default_font.ptr, default_font.len), true, 14)) orelse return fail();
        errdefer c.TTF_CloseFont(font);
        const engine = c.TTF_CreateRendererTextEngine(renderer) orelse return fail();
        errdefer c.TTF_DestroyRendererTextEngine(engine);
        const icons = std.heap.c_allocator.create(IconCache) catch return error.Sdl;
        icons.* = .{ .renderer = renderer };
        const integrated = options.titlebar == .integrated and macos.integrate(window);
        return .{ .window = window, .renderer = renderer, .shader = shader, .font = font, .engine = engine, .icons = icons, .integrated = integrated };
    }

    pub fn deinit(self: Surface) void {
        self.icons.deinit();
        std.heap.c_allocator.destroy(self.icons);
        c.TTF_DestroyRendererTextEngine(self.engine);
        c.TTF_CloseFont(self.font);
        if (self.shader) |shader| shader.deinit();
        c.SDL_DestroyRenderer(self.renderer);
        c.SDL_DestroyWindow(self.window);
    }

    /// A canvas at density 1. Callers update `density` from `SDL_GetWindowDisplayScale` each frame.
    pub fn canvas(self: Surface) Canvas {
        return .{ .renderer = self.renderer, .font = self.font, .engine = self.engine, .density = 1, .shader = self.shader, .icons = self.icons };
    }

    /// Where the window controls sit in window coordinates, when the app shares
    /// the title bar with them. Null with the system title bar.
    pub fn windowControls(self: Surface) ?Rect {
        return if (self.integrated) macos.bounds(self.window) else null;
    }

    /// Puts the window controls of an integrated title bar at `x`, centered on
    /// `center`, so they line up with the app's header.
    pub fn placeWindowControls(self: Surface, x: i32, center: i32) void {
        if (self.integrated) macos.place(self.window, x, center);
    }

    /// Shows or hides the window controls of an integrated title bar.
    pub fn showWindowControls(self: Surface, visible: bool, reduced: bool) void {
        if (self.integrated) macos.show(self.window, visible, reduced);
    }

    pub const Draggable = *const fn (context: *anyopaque, x: i32, y: i32) bool;

    /// With an integrated title bar, pressing where `draggable` returns true
    /// moves the window, as the title bar would. One window per process.
    pub fn dragWith(self: Surface, context: *anyopaque, draggable: Draggable) void {
        if (!self.integrated) return;
        drag_area = .{ .context = context, .draggable = draggable };
        _ = c.SDL_SetWindowHitTest(self.window, hitTest, null);
    }

    pub fn rendererName(self: Surface) [*:0]const u8 {
        return c.SDL_GetRendererName(self.renderer);
    }
};

var drag_area: struct { context: *anyopaque, draggable: Surface.Draggable } = undefined;

fn hitTest(_: ?*c.SDL_Window, point: [*c]const c.SDL_Point, _: ?*anyopaque) callconv(.c) c.SDL_HitTestResult {
    return if (drag_area.draggable(drag_area.context, point.*.x, point.*.y)) c.SDL_HITTEST_DRAGGABLE else c.SDL_HITTEST_NORMAL;
}
