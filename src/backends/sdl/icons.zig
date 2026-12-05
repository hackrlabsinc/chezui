//! Icon textures, rasterized once per icon and pixel size. They're white, so one
//! texture serves every color through SDL's color modulation.
const std = @import("std");
const s = @import("sdl");
const Icon = @import("chezui").Icon;

pub const IconCache = struct {
    renderer: *s.SDL_Renderer,
    entries: std.ArrayList(Entry) = .empty,

    const allocator = std.heap.c_allocator;

    const Entry = struct {
        svg: [*]const u8,
        size: u32,
        texture: *s.SDL_Texture,
    };

    pub fn deinit(self: *IconCache) void {
        for (self.entries.items) |entry| s.SDL_DestroyTexture(entry.texture);
        self.entries.deinit(allocator);
    }

    /// The texture for `icon` at `size` pixels square, rasterizing it on first use.
    pub fn get(self: *IconCache, icon: Icon, size: u32) ?*s.SDL_Texture {
        for (self.entries.items) |entry| {
            if (entry.svg == icon.svg.ptr and entry.size == size) return entry.texture;
        }
        const texture = self.rasterize(icon, size) catch return null;
        self.entries.append(allocator, .{ .svg = icon.svg.ptr, .size = size, .texture = texture }) catch {
            s.SDL_DestroyTexture(texture);
            return null;
        };
        return texture;
    }

    fn rasterize(self: *IconCache, icon: Icon, size: u32) !*s.SDL_Texture {
        const coverage = try icon.rasterize(allocator, size);
        defer allocator.free(coverage);
        const rgba = try allocator.alloc(u8, coverage.len * 4);
        defer allocator.free(rgba);
        for (coverage, 0..) |alpha, i| {
            rgba[i * 4 ..][0..4].* = .{ 255, 255, 255, alpha };
        }
        const side: c_int = @intCast(size);
        const texture = s.SDL_CreateTexture(self.renderer, s.SDL_PIXELFORMAT_RGBA32, s.SDL_TEXTUREACCESS_STATIC, side, side) orelse return error.Sdl;
        errdefer s.SDL_DestroyTexture(texture);
        if (!s.SDL_UpdateTexture(texture, null, rgba.ptr, side * 4)) return error.Sdl;
        _ = s.SDL_SetTextureBlendMode(texture, s.SDL_BLENDMODE_BLEND);
        return texture;
    }
};
