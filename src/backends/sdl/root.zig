//! SDL3 backend for ChezUI: a GPU canvas, the bundled font, and window setup.
const std = @import("std");
pub const c = @import("sdl");
pub const Canvas = @import("canvas.zig").Canvas;
pub const ShapeShader = @import("shape_shader.zig").ShapeShader;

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

    pub const Options = struct {
        title: [:0]const u8,
        width: i32,
        height: i32,
        min_width: i32 = 0,
        min_height: i32 = 0,
        /// A TrueType file to use instead of the bundled Inter.
        font_path: ?[*:0]const u8 = null,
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
        return .{ .window = window, .renderer = renderer, .shader = shader, .font = font, .engine = engine };
    }

    pub fn deinit(self: Surface) void {
        c.TTF_DestroyRendererTextEngine(self.engine);
        c.TTF_CloseFont(self.font);
        if (self.shader) |shader| shader.deinit();
        c.SDL_DestroyRenderer(self.renderer);
        c.SDL_DestroyWindow(self.window);
    }

    /// A canvas at density 1. Callers update `density` from `SDL_GetWindowDisplayScale` each frame.
    pub fn canvas(self: Surface) Canvas {
        return .{ .renderer = self.renderer, .font = self.font, .engine = self.engine, .density = 1, .shader = self.shader };
    }

    pub fn rendererName(self: Surface) [*:0]const u8 {
        return c.SDL_GetRendererName(self.renderer);
    }
};
