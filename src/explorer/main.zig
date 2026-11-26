const std = @import("std");
const s = @import("sdl");
const ui = @import("chezui");
const Rect = ui.Rect;
const ShapeShader = @import("shape_shader.zig").ShapeShader;
const kinds = std.enums.values(ui.Component);
const access = @import("linux_access");

const Canvas = struct {
    renderer: *s.SDL_Renderer,
    engine: *s.TTF_TextEngine,
    font: *s.TTF_Font,
    density: f32,
    shader: ?ShapeShader,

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
        c.rounded(r, @divTrunc(@min(r.w, r.h), 2), rgb);
    }

    pub fn rounded(c: Canvas, r: Rect, radius_px: i32, rgb: u24) void {
        const radius: f32 = @floatFromInt(radius_px);
        if (c.shader) |shader| {
            if (shader.paint(c.renderer, rect(r), radius, rgb, c.density)) return;
        }
        const h: f32 = @floatFromInt(r.h);
        const rows: usize = @intFromFloat(@ceil(h * c.density));
        c.color(rgb);
        for (0..rows) |row| {
            const y = (@as(f32, @floatFromInt(row)) + 0.5) / c.density;
            const dy = @max(0, radius - @min(y, h - y));
            const inset = radius - @sqrt(@max(0, radius * radius - dy * dy));
            var strip = rect(r);
            strip.y += y - 0.5 / c.density;
            strip.x += inset;
            strip.w -= 2 * inset;
            strip.h = 1 / c.density;
            _ = s.SDL_RenderFillRect(c.renderer, &strip);
        }
    }

    fn text(c: Canvas, x: i32, y: i32, label: [:0]const u8, rgb: u24) void {
        c.typeAt(x, y, label, rgb, 14, false);
    }

    fn typeAt(c: Canvas, x: i32, y: i32, label: [:0]const u8, rgb: u24, size: f32, centered: bool) void {
        _ = s.TTF_SetFontSize(c.font, size * c.density);
        const text_obj = s.TTF_CreateText(c.engine, c.font, label.ptr, label.len) orelse return;
        defer s.TTF_DestroyText(text_obj);
        _ = s.TTF_SetTextColor(text_obj, @truncate(rgb >> 16), @truncate(rgb >> 8), @truncate(rgb), 255);
        var width: c_int = 0;
        var height: c_int = 0;
        _ = s.TTF_GetTextSize(text_obj, &width, &height);
        _ = s.SDL_SetRenderScale(c.renderer, 1, 1);
        defer _ = s.SDL_SetRenderScale(c.renderer, c.density, c.density);
        const dx: f32 = if (centered) @as(f32, @floatFromInt(width)) / 2 else 0;
        const dy: f32 = if (centered) @as(f32, @floatFromInt(height)) / 2 else 0;
        _ = s.TTF_DrawRendererText(text_obj, @round(@as(f32, @floatFromInt(x)) * c.density - dx), @round(@as(f32, @floatFromInt(y)) * c.density - dy));
    }

    pub fn center(c: Canvas, r: Rect, label: [:0]const u8, rgb: u24) void {
        c.typeAt(r.x + @divFloor(r.w, 2), r.y + @divFloor(r.h, 2), label, rgb, 14, true);
    }
};

const App = struct {
    page: usize = 1,
    width: i32 = 960,
    height: i32 = 640,
    focus: enum { catalog, specimen, appearance } = .catalog,
    views: ui.SegmentedControl = .{ .labels = &.{ "List", "Board", "Timeline" }, .selected = 1 },
    appearance: ui.SegmentedControl = .{ .labels = &.{ "Dark", "Light" } },
    toggle: ui.Switch = .{},
    checkbox: ui.Checkbox = .{ .checked = true },
    button: ui.Button = .{ .label = "Add marker" },
    bold: ui.Toggle = .{ .label = "Bold" },
    alignment: ui.ToggleGroup,
    markers: usize = 0,

    fn actionPage(a: App) bool {
        return switch (kinds[a.page]) {
            .button, .toggle, .toggle_group => true,
            else => false,
        };
    }

    fn themeRect(a: App) Rect {
        return .{ .x = a.width - 172, .y = 16, .w = 148, .h = 32 };
    }

    fn row(i: usize) Rect {
        return .{ .x = 16, .y = 120 + @as(i32, @intCast(i)) * 44, .w = 184, .h = 36 };
    }

    fn specimen(a: App) Rect {
        const w: i32 = switch (kinds[a.page]) {
            .segmented_control => 240,
            .switch_control => 46,
            .checkbox => 24,
            .progress => 128,
            .badge => 76,
            .button, .toggle => 118,
            .toggle_group => 212,
        };
        const h: i32 = switch (kinds[a.page]) {
            .switch_control, .checkbox => 24,
            .progress => 8,
            .badge => 28,
            .segmented_control, .button, .toggle, .toggle_group => 38,
        };
        return .{ .x = @min(a.width - 48, 824) - w, .y = 224 - @divTrunc(h, 2), .w = w, .h = h };
    }

    fn draw(a: App, c: Canvas) void {
        const theme = if (a.appearance.selected == 0) ui.Theme.dark else ui.Theme.light;
        c.color(theme.background);
        _ = s.SDL_RenderClear(c.renderer);
        c.fill(.{ .x = 0, .y = 0, .w = 212, .h = a.height }, theme.panel);
        c.typeAt(24, 19, "ChezUI", theme.ink, 23, false);
        a.appearance.draw(c, a.themeRect(), theme);
        c.text(24, 87, "Components", theme.muted);
        for (kinds, 0..) |kind, i| {
            const r = row(i);
            if (i == a.page) c.rounded(r, 8, theme.raised);
            c.text(r.x + 12, r.y + 8, kind.title(), theme.ink);
        }
        c.text(240, 22, "Component explorer", theme.muted);
        c.typeAt(240, 85, kinds[a.page].title(), theme.ink, 32, false);
        c.text(240, 154, "Preview", theme.muted);
        c.rounded(.{ .x = 240, .y = 184, .w = @min(608, a.width - 264), .h = 80 }, 12, theme.panel);
        c.text(260, 214, switch (kinds[a.page]) {
            .switch_control => "Show guides",
            .checkbox => "Snap to grid",
            .progress => "Exporting",
            .badge => "Review status",
            .segmented_control => "View",
            .button => if (a.markers == 0) "Markers" else "Marker added",
            .toggle => "Text style",
            .toggle_group => "Alignment",
        }, theme.ink);
        switch (kinds[a.page]) {
            .segmented_control => a.views.draw(c, a.specimen(), theme),
            .switch_control => a.toggle.draw(c, a.specimen(), theme),
            .checkbox => a.checkbox.draw(c, a.specimen(), theme),
            .progress => (ui.Progress{ .fraction = 0.62 }).draw(c, a.specimen(), theme),
            .badge => (ui.Badge{ .label = "In review" }).draw(c, a.specimen(), theme),
            .button => a.button.draw(c, a.specimen(), theme, a.focus == .specimen),
            .toggle => a.bold.draw(c, a.specimen(), theme, a.focus == .specimen),
            .toggle_group => a.alignment.draw(c, a.specimen(), theme, a.focus == .specimen),
        }
        const focused = switch (a.focus) {
            .catalog => row(a.page),
            .appearance => a.themeRect(),
            .specimen => a.specimen(),
        };
        c.color(theme.ink);
        if (!(a.actionPage() and a.focus == .specimen)) _ = s.SDL_RenderRect(c.renderer, &Canvas.rect(.{ .x = focused.x - 3, .y = focused.y - 3, .w = focused.w + 6, .h = focused.h + 6 }));
        if (a.actionPage() and a.height >= 580) {
            c.text(240, 298, "States", theme.muted);
            for ([_][:0]const u8{ "Default", "Focused", "Pressed", "Disabled" }, 0..) |label, i| {
                var r = a.specimen();
                r.y = 336 + @as(i32, @intCast(i)) * 48;
                c.text(260, r.y + 9, label, theme.ink);
                switch (kinds[a.page]) {
                    .button => (ui.Button{ .label = a.button.label, .down = i == 2, .disabled = i == 3 }).draw(c, r, theme, i == 1),
                    .toggle => (ui.Toggle{ .label = a.bold.label, .pressed = i == 2, .disabled = i == 3 }).draw(c, r, theme, i == 1),
                    .toggle_group => {
                        var items = [_]ui.Toggle{ .{ .label = "Left" }, .{ .label = "Center", .pressed = i == 2 }, .{ .label = "Right" } };
                        (ui.ToggleGroup{ .name = "Alignment", .items = &items, .cursor = 1, .disabled = i == 3 }).draw(c, r, theme, i == 1);
                    },
                    else => unreachable,
                }
            }
        }
        c.text(240, a.height - 38, "Tab   Focus       ↑ ↓   Browse       Space   Activate", theme.muted);
    }

    fn click(a: *App, x: i32, y: i32) void {
        for (kinds, 0..) |_, i| {
            if (row(i).contains(x, y)) {
                a.page = i;
                a.focus = .catalog;
                return;
            }
        }
        if (a.themeRect().contains(x, y)) {
            a.focus = .appearance;
            a.appearance.click(a.themeRect(), x, y);
        } else if (a.interactive() and a.specimen().contains(x, y)) {
            a.focus = .specimen;
            switch (kinds[a.page]) {
                .segmented_control => a.views.click(a.specimen(), x, y),
                .switch_control => a.toggle.activate(),
                .checkbox => a.checkbox.activate(),
                .button => if (a.button.release()) {
                    a.markers += 1;
                },
                .toggle => a.bold.activate(),
                .toggle_group => a.alignment.click(a.specimen(), x, y),
                .progress, .badge => {},
            }
        }
    }

    fn key(a: *App, code: s.SDL_Keycode, shift: bool) void {
        if (code == s.SDLK_TAB) {
            a.button.down = false;
            a.focus = @fromBackingInt(@intCast((@as(usize, @backingInt(a.focus)) + (if (shift) @as(usize, 2) else 1)) % 3));
            if (a.focus == .specimen and !a.interactive()) a.focus = if (shift) .catalog else .appearance;
            return;
        }
        const back = code == s.SDLK_LEFT or code == s.SDLK_UP;
        const activate = code == s.SDLK_SPACE or code == s.SDLK_RETURN;
        if (!back and !activate and code != s.SDLK_RIGHT and code != s.SDLK_DOWN) return;
        switch (a.focus) {
            .catalog => if (activate) {
                if (a.interactive()) a.focus = .specimen;
            } else {
                a.page = (a.page + (if (back) kinds.len - 1 else @as(usize, 1))) % kinds.len;
            },
            .appearance => a.appearance.move(!back),
            .specimen => switch (kinds[a.page]) {
                .segmented_control => a.views.move(!back),
                .switch_control => if (activate) a.toggle.activate(),
                .checkbox => if (activate) a.checkbox.activate(),
                .button => if (activate) a.button.begin(),
                .toggle => if (activate) a.bold.activate(),
                .toggle_group => if (activate) a.alignment.activate(a.alignment.cursor) else a.alignment.move(!back),
                .progress, .badge => {},
            },
        }
    }

    fn interactive(a: App) bool {
        return switch (kinds[a.page]) {
            .progress, .badge => false,
            .button => !a.button.disabled,
            .toggle => !a.bold.disabled,
            .toggle_group => a.alignment.focusable(),
            else => true,
        };
    }

    fn keyUp(a: *App, code: s.SDL_Keycode) void {
        if ((code == s.SDLK_RETURN or code == s.SDLK_SPACE) and a.focus == .specimen and kinds[a.page] == .button and a.button.release()) a.markers += 1;
    }
};

const ExplorerAccess = struct {
    tree: access.Tree,
    pages: [kinds.len]*access.Node,
    page: ?usize = null,
    specimen: ?*access.Node = null,
    children: [3]*access.Node = undefined,
    theme: [2]*access.Node,
    const control_id = 100;
    const theme_id = 200;

    fn control(name: [:0]const u8, focused: bool, pressed: ?bool) ui.AccessibleNode {
        return .{ .name = name, .role = if (pressed != null) .toggle_button else .button, .disabled = false, .focused = focused, .pressed = pressed };
    }
    fn init(app: *App) ExplorerAccess {
        const tree = access.Tree.init("ChezUI", "Component explorer", activate, app);
        var a = ExplorerAccess{ .tree = tree, .pages = undefined, .theme = undefined };
        const catalog = access.add(tree.window, .{ .name = "Components", .role = .group, .disabled = false, .focused = false }, 0);
        for (kinds, 0..) |kind, i| a.pages[i] = access.add(catalog, control(kind.title(), false, i == app.page), @intCast(i + 1));
        const appearance = access.add(tree.window, .{ .name = "Appearance", .role = .group, .disabled = false, .focused = false }, 0);
        for (app.appearance.labels, 0..) |label, i| a.theme[i] = access.add(appearance, control(label, false, i == app.appearance.selected), @intCast(theme_id + i));
        return a;
    }
    fn sync(a: *ExplorerAccess, app: *App, window_focused: bool) void {
        const focused = window_focused and app.focus == .specimen;
        for (kinds, 0..) |kind, i| access.update(a.pages[i], control(kind.title(), window_focused and app.focus == .catalog and i == app.page, i == app.page));
        for (app.appearance.labels, 0..) |label, i| access.update(a.theme[i], control(label, window_focused and app.focus == .appearance and i == app.appearance.selected, i == app.appearance.selected));
        const info: ui.AccessibleNode = switch (kinds[app.page]) {
            .button => app.button.node(focused),
            .toggle => app.bold.node(focused),
            .toggle_group => app.alignment.node(),
            .switch_control => control("Show guides", focused, app.toggle.checked),
            .checkbox => control("Snap to grid", focused, app.checkbox.checked),
            else => .{ .name = kinds[app.page].title(), .role = .group, .disabled = false, .focused = false },
        };
        if (a.page != app.page) {
            if (a.specimen) |old| access.remove(a.tree.window, old);
            a.page = app.page;
            a.specimen = access.add(a.tree.window, info, control_id);
            if (kinds[app.page] == .toggle_group) for (app.alignment.items, 0..) |_, i| {
                a.children[i] = access.add(a.specimen.?, app.alignment.child(i, focused), @intCast(control_id + 1 + i));
            };
        }
        access.update(a.specimen.?, info);
        if (kinds[app.page] == .toggle_group) for (app.alignment.items, 0..) |_, i| {
            access.update(a.children[i], app.alignment.child(i, focused));
        };
    }
    fn activate(ptr: *anyopaque, id: c_uint) callconv(.c) bool {
        const app: *App = @ptrCast(@alignCast(ptr));
        if (id >= 1 and id <= kinds.len) {
            app.page = id - 1;
            app.focus = .catalog;
            app.button.down = false;
        } else if (id >= theme_id and id < theme_id + 2) {
            app.appearance.selected = id - theme_id;
            app.focus = .appearance;
        } else if (id == control_id and app.interactive()) {
            app.focus = .specimen;
            app.key(s.SDLK_RETURN, false);
            app.keyUp(s.SDLK_RETURN);
        } else if (kinds[app.page] == .toggle_group and id > control_id and id <= control_id + app.alignment.items.len) {
            app.focus = .specimen;
            app.alignment.activate(id - control_id - 1);
        } else return false;
        var event = std.mem.zeroes(s.SDL_Event);
        event.type = s.SDL_EVENT_USER;
        return s.SDL_PushEvent(&event);
    }
};

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (!s.SDL_Init(s.SDL_INIT_VIDEO)) return sdlError();
    defer s.SDL_Quit();
    const capture = args.len >= 3 and std.mem.eql(u8, args[1], "--capture");
    const w = if (capture and args.len >= 5) try std.fmt.parseInt(i32, args[3], 10) else 960;
    const h = if (capture and args.len >= 5) try std.fmt.parseInt(i32, args[4], 10) else 640;
    const window = s.SDL_CreateWindow("ChezUI / Component explorer", w, h, s.SDL_WINDOW_RESIZABLE | s.SDL_WINDOW_HIGH_PIXEL_DENSITY) orelse return sdlError();
    defer s.SDL_DestroyWindow(window);
    const renderer = s.SDL_CreateRenderer(window, "gpu") orelse s.SDL_CreateRenderer(window, null) orelse return sdlError();
    defer s.SDL_DestroyRenderer(renderer);
    _ = s.SDL_SetRenderDrawBlendMode(renderer, s.SDL_BLENDMODE_BLEND);
    const shader = ShapeShader.init(renderer);
    defer if (shader) |value| value.deinit();
    _ = s.SDL_SetWindowMinimumSize(window, 620, 400);
    if (!s.TTF_Init()) return sdlError();
    defer s.TTF_Quit();
    const bytes = @embedFile("fonts/Inter.ttf");
    const override = s.SDL_getenv("CHEZUI_FONT");
    const font = (if (override != null) s.TTF_OpenFont(override, 14) else s.TTF_OpenFontIO(s.SDL_IOFromConstMem(bytes.ptr, bytes.len), true, 14)) orelse return sdlError();
    defer s.TTF_CloseFont(font);
    const engine = s.TTF_CreateRendererTextEngine(renderer) orelse return sdlError();
    defer s.TTF_DestroyRendererTextEngine(engine);
    var items = [_]ui.Toggle{ .{ .label = "Left", .pressed = true }, .{ .label = "Center" }, .{ .label = "Right" } };
    var app: App = .{ .width = w, .height = h, .alignment = .{ .name = "Alignment", .items = &items } };
    if (capture and args.len >= 7) {
        for (kinds, 0..) |kind, i| {
            if (std.mem.eql(u8, kind.title(), args[6])) {
                app.page = i;
                break;
            }
        } else return error.UnknownComponent;
    }
    var canvas: Canvas = .{ .renderer = renderer, .font = font, .engine = engine, .density = 1, .shader = shader };
    std.debug.print("Renderer: {s}, rounded shader: {}\n", .{ s.SDL_GetRendererName(renderer), shader != null });
    if (args.len == 2 and std.mem.eql(u8, args[1], "--smoke")) {
        for (0..2) |theme| {
            app.appearance.selected = theme;
            for (kinds, 0..) |kind, i| {
                app.page = i;
                app.draw(canvas);
                if (!s.SDL_RenderPresent(renderer)) return sdlError();
                std.debug.print("{s}: {s}\n", .{ app.appearance.labels[theme], kind.title() });
            }
        }
        return;
    }
    var accessibility: ?ExplorerAccess = if (capture) null else ExplorerAccess.init(&app);
    defer if (accessibility) |*a| a.tree.deinit();
    while (true) {
        var pw: c_int = 0;
        var ph: c_int = 0;
        if (!s.SDL_GetRenderOutputSize(renderer, &pw, &ph)) return sdlError();
        canvas.density = @max(1, s.SDL_GetWindowDisplayScale(window));
        if (capture and args.len >= 8) {
            canvas.density = try std.fmt.parseFloat(f32, args[7]);
            if (canvas.density != 1 and canvas.density != 2) return error.InvalidCaptureDensity;
        }
        app.width = @intFromFloat(@as(f32, @floatFromInt(pw)) / canvas.density);
        app.height = @intFromFloat(@as(f32, @floatFromInt(ph)) / canvas.density);
        _ = s.SDL_SetRenderScale(renderer, canvas.density, canvas.density);
        if (capture and args.len >= 6 and std.mem.eql(u8, args[5], "light")) app.appearance.selected = 1;
        app.draw(canvas);
        if (capture) {
            const frame = s.SDL_RenderReadPixels(renderer, null) orelse return sdlError();
            defer s.SDL_DestroySurface(frame);
            if (!s.SDL_SavePNG(frame, args[2].ptr)) return sdlError();
            std.debug.print("Captured {d}x{d}: {s}\n", .{ pw, ph, args[2] });
            return;
        }
        if (!s.SDL_RenderPresent(renderer)) return sdlError();
        if (accessibility) |*a| a.sync(&app, s.SDL_GetWindowFlags(window) & s.SDL_WINDOW_INPUT_FOCUS != 0);
        var event: s.SDL_Event = undefined;
        if (accessibility == null or !accessibility.?.tree.available) {
            if (!s.SDL_WaitEvent(&event)) return sdlError();
        } else while (true) {
            access.chez_atspi_dispatch();
            if (s.SDL_WaitEventTimeout(&event, 32)) break;
        }
        switch (event.type) {
            s.SDL_EVENT_QUIT => return,
            s.SDL_EVENT_KEY_DOWN => if (!event.key.repeat) app.key(event.key.key, event.key.mod & s.SDL_KMOD_SHIFT != 0),
            s.SDL_EVENT_KEY_UP => app.keyUp(event.key.key),
            s.SDL_EVENT_WINDOW_FOCUS_LOST => app.button.down = false,
            s.SDL_EVENT_MOUSE_BUTTON_DOWN => if (event.button.button == s.SDL_BUTTON_LEFT and kinds[app.page] == .button) {
                if (s.SDL_ConvertEventToRenderCoordinates(renderer, &event) and app.specimen().contains(@intFromFloat(@floor(event.button.x)), @intFromFloat(@floor(event.button.y)))) {
                    app.button.begin();
                    app.focus = .specimen;
                }
            },
            s.SDL_EVENT_MOUSE_BUTTON_UP => if (event.button.button == s.SDL_BUTTON_LEFT) {
                if (s.SDL_ConvertEventToRenderCoordinates(renderer, &event)) app.click(@intFromFloat(@floor(event.button.x)), @intFromFloat(@floor(event.button.y)));
                app.button.down = false;
            },
            else => {},
        }
    }
}

fn sdlError() error{SDL} {
    std.log.err("{s}", .{s.SDL_GetError()});
    return error.SDL;
}

test "keyboard routes activation to focused actions and skips disabled specimens" {
    var items = [_]ui.Toggle{ .{ .label = "Left" }, .{ .label = "Center", .disabled = true }, .{ .label = "Right" } };
    var app = App{ .alignment = .{ .name = "Alignment", .items = &items } };
    for (kinds, 0..) |kind, i| {
        app.page = i;
        app.focus = .catalog;
        switch (kind) {
            .button => {
                app.key(s.SDLK_TAB, false);
                try std.testing.expect(app.focus == .specimen);
                app.key(s.SDLK_SPACE, false);
                try std.testing.expect(app.button.down and app.markers == 0);
                app.keyUp(s.SDLK_SPACE);
                try std.testing.expectEqual(@as(usize, 1), app.markers);
                app.key(s.SDLK_RETURN, false);
                app.key(s.SDLK_TAB, false);
                app.keyUp(s.SDLK_RETURN);
                try std.testing.expectEqual(@as(usize, 1), app.markers);
                app.button.disabled = true;
                app.key(s.SDLK_TAB, true);
                try std.testing.expect(app.focus == .catalog);
            },
            .toggle => {
                app.key(s.SDLK_RETURN, false);
                app.key(s.SDLK_SPACE, false);
                try std.testing.expect(app.bold.node(true).pressed.?);
                app.key(s.SDLK_RETURN, false);
                try std.testing.expect(!app.bold.pressed);
            },
            .toggle_group => {
                app.key(s.SDLK_TAB, false);
                app.key(s.SDLK_RIGHT, false);
                app.key(s.SDLK_SPACE, false);
                const child = app.alignment.child(2, true);
                try std.testing.expect(child.focused and child.pressed.? and child.role == .toggle_button);
                try std.testing.expectEqualStrings("Right", child.name);
                app.key(s.SDLK_LEFT, false);
                try std.testing.expect(app.alignment.cursor == 0 and items[2].pressed);
            },
            else => {},
        }
    }
}
