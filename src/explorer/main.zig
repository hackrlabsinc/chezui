const std = @import("std");
const s = @import("sdl");
const ui = @import("chezui");
const Rect = ui.Rect;
const kinds = std.enums.values(ui.Component);

const Canvas = struct {
    renderer: *s.SDL_Renderer,

    fn color(c: Canvas, rgb: u24) void {
        _ = s.SDL_SetRenderDrawColor(c.renderer, @truncate(rgb >> 16), @truncate(rgb >> 8), @truncate(rgb), 255);
    }

    fn rect(r: Rect) s.SDL_FRect {
        return .{ .x = @floatFromInt(r.x), .y = @floatFromInt(r.y), .w = @floatFromInt(r.w), .h = @floatFromInt(r.h) };
    }

    fn fill(c: Canvas, r: Rect, rgb: u24) void {
        c.color(rgb);
        _ = s.SDL_RenderFillRect(c.renderer, &rect(r));
    }

    pub fn pill(c: Canvas, r: Rect, rgb: u24) void {
        const radius: f32 = @as(f32, @floatFromInt(r.h)) / 2;
        for (0..@intCast(r.h)) |row| {
            const dy = @as(f32, @floatFromInt(row)) + 0.5 - radius;
            const inset: i32 = @intFromFloat(@round(radius - @sqrt(radius * radius - dy * dy)));
            c.fill(.{ .x = r.x + inset, .y = r.y + @as(i32, @intCast(row)), .w = r.w - 2 * inset, .h = 1 }, rgb);
        }
    }

    fn text(c: Canvas, x: i32, y: i32, label: [:0]const u8, rgb: u24) void {
        c.color(rgb);
        _ = s.SDL_RenderDebugText(c.renderer, @floatFromInt(x), @floatFromInt(y), label.ptr);
    }

    pub fn center(c: Canvas, r: Rect, label: [:0]const u8, rgb: u24) void {
        c.text(r.x + @divFloor(r.w - 8 * @as(i32, @intCast(label.len)), 2), r.y + @divFloor(r.h - 8, 2), label, rgb);
    }
};

const App = struct {
    page: usize = 0,
    focus: enum { catalog, specimen, appearance } = .catalog,
    views: ui.SegmentedControl = .{ .labels = &.{ "List", "Board", "Timeline" }, .selected = 1 },
    appearance: ui.SegmentedControl = .{ .labels = &.{ "Dark", "Light" } },
    toggle: ui.Toggle = .{},

    const theme_rect: Rect = .{ .x = 580, .y = 20, .w = 156, .h = 32 };
    const choices: Rect = .{ .x = 330, .y = 218, .w = 312, .h = 42 };
    const track: Rect = .{ .x = 460, .y = 222, .w = 54, .h = 30 };

    fn row(i: usize) Rect {
        return .{ .x = 16, .y = 120 + @as(i32, @intCast(i)) * 44, .w = 184, .h = 36 };
    }

    fn specimen(a: App) Rect {
        return switch (kinds[a.page]) {
            .segmented_control => choices,
            .toggle => track,
        };
    }

    fn draw(a: App, c: Canvas) void {
        const theme = if (a.appearance.selected == 0) ui.Theme.dark else ui.Theme.light;
        c.color(theme.background);
        _ = s.SDL_RenderClear(c.renderer);
        c.fill(.{ .x = 0, .y = 0, .w = 760, .h = 72 }, theme.panel);
        c.text(24, 32, "ChezUI / Component explorer", theme.ink);
        a.appearance.draw(c, theme_rect, theme);
        c.text(24, 92, "Components", theme.ink);
        for (kinds, 0..) |kind, i| {
            const r = row(i);
            if (i == a.page) c.pill(r, theme.raised);
            c.text(r.x + 12, r.y + 14, kind.title(), theme.ink);
        }
        c.fill(.{ .x = 224, .y = 88, .w = 512, .h = 282 }, theme.panel);
        c.text(248, 112, kinds[a.page].title(), theme.ink);
        switch (kinds[a.page]) {
            .segmented_control => a.views.draw(c, choices, theme),
            .toggle => a.toggle.draw(c, track, theme),
        }
        const focused = switch (a.focus) {
            .catalog => row(a.page),
            .appearance => theme_rect,
            .specimen => a.specimen(),
        };
        c.color(theme.ink);
        _ = s.SDL_RenderRect(c.renderer, &Canvas.rect(.{ .x = focused.x - 3, .y = focused.y - 3, .w = focused.w + 6, .h = focused.h + 6 }));
        c.text(24, 400, "Tab: focus    Arrows: choose    Space: activate", theme.ink);
        _ = s.SDL_RenderPresent(c.renderer);
    }

    fn click(a: *App, x: i32, y: i32) void {
        for (kinds, 0..) |_, i| {
            if (row(i).contains(x, y)) {
                a.page = i;
                a.focus = .catalog;
                return;
            }
        }
        if (theme_rect.contains(x, y)) {
            a.focus = .appearance;
            a.appearance.click(theme_rect, x, y);
        } else if (a.specimen().contains(x, y)) {
            a.focus = .specimen;
            switch (kinds[a.page]) {
                .segmented_control => a.views.click(choices, x, y),
                .toggle => a.toggle.activate(),
            }
        }
    }

    fn key(a: *App, code: s.SDL_Keycode, shift: bool) void {
        if (code == s.SDLK_TAB) {
            a.focus = @fromBackingInt(@intCast((@as(usize, @backingInt(a.focus)) + (if (shift) @as(usize, 2) else 1)) % 3));
            return;
        }
        const back = code == s.SDLK_LEFT or code == s.SDLK_UP;
        const activate = code == s.SDLK_SPACE or code == s.SDLK_RETURN;
        if (!back and !activate and code != s.SDLK_RIGHT and code != s.SDLK_DOWN) return;
        switch (a.focus) {
            .catalog => if (activate) {
                a.focus = .specimen;
            } else {
                a.page = (a.page + (if (back) kinds.len - 1 else @as(usize, 1))) % kinds.len;
            },
            .appearance => a.appearance.move(!back),
            .specimen => switch (kinds[a.page]) {
                .segmented_control => a.views.move(!back),
                .toggle => if (activate) a.toggle.activate(),
            },
        }
    }
};

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (!s.SDL_Init(s.SDL_INIT_VIDEO)) return sdlError();
    defer s.SDL_Quit();
    var window: ?*s.SDL_Window = null;
    var renderer: ?*s.SDL_Renderer = null;
    if (!s.SDL_CreateWindowAndRenderer("ChezUI / Component explorer", 760, 436, s.SDL_WINDOW_RESIZABLE, &window, &renderer)) return sdlError();
    defer s.SDL_DestroyWindow(window);
    defer s.SDL_DestroyRenderer(renderer);
    if (!s.SDL_SetRenderLogicalPresentation(renderer, 760, 436, s.SDL_LOGICAL_PRESENTATION_LETTERBOX)) return sdlError();
    var app: App = .{};
    const canvas: Canvas = .{ .renderer = renderer.? };
    if (args.len == 2 and std.mem.eql(u8, args[1], "--smoke")) {
        for (0..2) |theme| {
            app.appearance.selected = theme;
            for (kinds, 0..) |kind, i| {
                app.page = i;
                app.draw(canvas);
                std.debug.print("{s}: {s}\n", .{ app.appearance.labels[theme], kind.title() });
            }
        }
        return;
    }
    while (true) {
        app.draw(canvas);
        var event: s.SDL_Event = undefined;
        if (!s.SDL_WaitEvent(&event)) return sdlError();
        switch (event.type) {
            s.SDL_EVENT_QUIT => return,
            s.SDL_EVENT_KEY_DOWN => if (!event.key.repeat) app.key(event.key.key, event.key.mod & s.SDL_KMOD_SHIFT != 0),
            s.SDL_EVENT_MOUSE_BUTTON_UP => if (event.button.button == s.SDL_BUTTON_LEFT) {
                if (s.SDL_ConvertEventToRenderCoordinates(renderer, &event)) app.click(@intFromFloat(@floor(event.button.x)), @intFromFloat(@floor(event.button.y)));
            },
            else => {},
        }
    }
}

fn sdlError() error{SDL} {
    std.log.err("{s}", .{s.SDL_GetError()});
    return error.SDL;
}
