const std = @import("std");
const s = @import("sdl");
const ui = @import("chezui");

pub const ShapeShader = struct {
    device: *s.SDL_GPUDevice,
    shader: *s.SDL_GPUShader,
    state: *s.SDL_GPURenderState,

    pub fn init(renderer: *s.SDL_Renderer) ?ShapeShader {
        const device = s.SDL_GetGPURendererDevice(renderer) orelse return null;
        const code = @embedFile("shaders/rounded.spv");
        var info = std.mem.zeroes(s.SDL_GPUShaderCreateInfo);
        info.code = code.ptr;
        info.code_size = code.len;
        info.entrypoint = "main";
        info.format = s.SDL_GPU_SHADERFORMAT_SPIRV;
        info.stage = s.SDL_GPU_SHADERSTAGE_FRAGMENT;
        info.num_uniform_buffers = 1;
        const shader = s.SDL_CreateGPUShader(device, &info) orelse return null;
        var state_info = std.mem.zeroes(s.SDL_GPURenderStateCreateInfo);
        state_info.fragment_shader = shader;
        const state = s.SDL_CreateGPURenderState(renderer, &state_info) orelse {
            s.SDL_ReleaseGPUShader(device, shader);
            return null;
        };
        return .{ .device = device, .shader = shader, .state = state };
    }

    pub fn deinit(self: ShapeShader) void {
        s.SDL_DestroyGPURenderState(self.state);
        s.SDL_ReleaseGPUShader(self.device, self.shader);
    }

    pub fn paint(self: ShapeShader, renderer: *s.SDL_Renderer, r: s.SDL_FRect, radius: f32, color: u24, density: f32, blur: f32, opacity: f32) bool {
        return self.shape(renderer, r, radius, color, density, blur, opacity, 0, 0);
    }
    pub fn shape(self: ShapeShader, renderer: *s.SDL_Renderer, r: s.SDL_FRect, radius: f32, color: u24, density: f32, blur: f32, opacity: f32, stroke: f32, mode: f32) bool {
        const uniforms = [12]f32{
            r.x * density,                              r.y * density,                                     r.w * density,                              r.h * density,
            @as(f32, @floatFromInt(color >> 16)) / 255, @as(f32, @floatFromInt((color >> 8) & 255)) / 255, @as(f32, @floatFromInt(color & 255)) / 255, opacity,
            radius * density,                           blur * density,                                    stroke,                                     mode,
        };
        if (!s.SDL_SetGPURenderStateFragmentUniforms(self.state, 0, &uniforms, @sizeOf(@TypeOf(uniforms)))) return false;
        if (!s.SDL_SetGPURenderState(renderer, self.state)) return false;
        defer _ = s.SDL_SetGPURenderState(renderer, null);
        const pad = blur * 3;
        return s.SDL_RenderFillRect(renderer, &.{ .x = r.x - pad, .y = r.y - pad, .w = r.w + 2 * pad, .h = r.h + 2 * pad });
    }
};
