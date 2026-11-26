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
            if (shader.paint(c.renderer, rect(r), radius, rgb, c.density, 0, 1)) return;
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

    pub fn shadow(c: Canvas, r: Rect, radius: i32, blur: f32, offset: i32, t: ui.Theme) void {
        var bounds = rect(r);
        bounds.y += @floatFromInt(offset);
        if (c.shader) |shader| _ = shader.paint(c.renderer, bounds, @floatFromInt(radius), t.shadow_color, c.density, blur, t.shadow_opacity);
    }
    pub fn text(c: Canvas, x: i32, y: i32, label: [:0]const u8, rgb: u24) void {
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
    quality: ui.RadioGroup = .{ .name = "Playback quality", .options = &.{} },
    overlays: ui.CheckboxGroup = .{ .name = "Viewer overlays", .options = &.{} },
    markers: usize = 0,
    opacity: ui.Slider = .{ .label = "Clip opacity", .range = .{ .value = 65 }, .step = 5 },
    storage: ui.Meter = .{ .label = "Cache usage", .range = .{ .value = 72 } },
    hover: [3]f32 = .{ 0, 0, 0 },
    hovered: ?usize = null,
    pointer_x: i32 = -1,
    pointer_y: i32 = -1,
    reduced_motion: bool = false,

    fn pointer(a: *App, x: i32, y: i32) bool {
        a.pointer_x = x;
        a.pointer_y = y;
        a.hovered = switch (kinds[a.page]) {
            .radio_group => a.quality.hit(a.specimen(), x, y),
            .checkbox_group => a.overlays.hit(a.specimen(), x, y),
            else => if (a.interactive() and a.specimen().contains(x, y)) 0 else null,
        };
        if (a.hovered != null or a.themeRect().contains(x, y)) return true;
        for (0..kinds.len) |i| if (row(i).contains(x, y)) return true;
        return false;
    }
    fn animate(a: *App, elapsed_ms: u64) bool {
        const step: f32 = if (a.reduced_motion) 1 else @min(1, @as(f32, @floatFromInt(elapsed_ms)) / 120);
        var active = false;
        for (&a.hover, 0..) |*level, i| {
            const target: f32 = if (a.hovered == i) 1 else 0;
            level.* = if (level.* < target) @min(target, level.* + step) else @max(target, level.* - step);
            active = active or level.* != target;
        }
        return active;
    }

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
        return .{ .x = 16, .y = 120 + @as(i32, @intCast(i)) * 40, .w = 184, .h = 36 };
    }

    fn specimen(a: App) Rect {
        if (a.rangePage()) return .{ .x = 260, .y = 246, .w = @min(564, a.width - 308), .h = if (kinds[a.page] == .slider) 36 else 10 };
        if (a.choicePage()) return .{ .x = 252, .y = 232, .w = @min(576, a.width - 288), .h = 132 };
        const w: i32 = switch (kinds[a.page]) {
            .segmented_control => 240,
            .switch_control => 46,
            .checkbox => 24,
            .progress => 128,
            .badge => 76,
            .button, .toggle => 118,
            .toggle_group => 212,
            .radio_group, .checkbox_group, .slider, .meter => unreachable,
        };
        const h: i32 = switch (kinds[a.page]) {
            .switch_control, .checkbox => 24,
            .progress => 8,
            .badge => 28,
            .segmented_control, .button, .toggle, .toggle_group => 38,
            .radio_group, .checkbox_group, .slider, .meter => unreachable,
        };
        return .{ .x = @min(a.width - 48, 824) - w, .y = 224 - @divTrunc(h, 2), .w = w, .h = h };
    }
    fn choicePage(a: App) bool {
        return kinds[a.page] == .radio_group or kinds[a.page] == .checkbox_group;
    }
    fn rangePage(a: App) bool {
        return kinds[a.page] == .slider or kinds[a.page] == .meter;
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
            if (i == a.page) c.rounded(r, 8, theme.raised) else if (r.contains(a.pointer_x, a.pointer_y)) c.rounded(r, 8, ui.blend(theme.panel, theme.raised, 0.5));
            c.text(r.x + 12, r.y + 8, kind.title(), theme.ink);
        }
        c.text(240, 22, "Component explorer", theme.muted);
        c.typeAt(240, 85, kinds[a.page].title(), theme.ink, 32, false);
        c.text(240, 154, "Preview", theme.muted);
        const surface = Rect{ .x = 240, .y = 184, .w = @min(608, a.width - 264), .h = if (a.choicePage()) 192 else if (a.rangePage()) 128 else 80 };
        c.shadow(surface, 12, 4, 3, theme);
        c.rounded(surface, 12, theme.panel);
        c.text(260, 214, switch (kinds[a.page]) {
            .switch_control => "Show guides",
            .checkbox => "Snap to grid",
            .progress => "Exporting",
            .badge => "Review status",
            .segmented_control => "View",
            .button => if (a.markers == 0) "Markers" else "Marker added",
            .toggle => "Text style",
            .toggle_group => "Alignment",
            .radio_group => a.quality.name,
            .checkbox_group => a.overlays.name,
            .slider => a.opacity.label,
            .meter => a.storage.label,
        }, theme.ink);
        var interactive_theme = theme;
        interactive_theme.raised = ui.blend(theme.raised, theme.ink, 0.12 * a.hover[0]);
        interactive_theme.accent = ui.blend(theme.accent, theme.on_accent, 0.09 * a.hover[0]);
        switch (kinds[a.page]) {
            .segmented_control => a.views.draw(c, a.specimen(), interactive_theme),
            .switch_control => a.toggle.draw(c, a.specimen(), interactive_theme),
            .checkbox => a.checkbox.draw(c, a.specimen(), interactive_theme),
            .progress => (ui.Progress{ .fraction = 0.62 }).draw(c, a.specimen(), theme),
            .badge => (ui.Badge{ .label = "In review" }).draw(c, a.specimen(), theme),
            .button => a.button.draw(c, a.specimen(), interactive_theme, a.focus == .specimen),
            .toggle => a.bold.draw(c, a.specimen(), interactive_theme, a.focus == .specimen),
            .toggle_group => a.alignment.draw(c, a.specimen(), interactive_theme, a.focus == .specimen),
            .radio_group => a.quality.drawHovered(c, a.specimen(), theme, a.focus == .specimen, &a.hover),
            .checkbox_group => a.overlays.drawHovered(c, a.specimen(), theme, a.focus == .specimen, &a.hover),
            .slider => a.opacity.draw(c, a.specimen(), interactive_theme, a.focus == .specimen),
            .meter => a.storage.draw(c, a.specimen(), theme),
        }
        if (a.rangePage()) {
            var buffer: [32]u8 = undefined;
            const value = if (kinds[a.page] == .slider) a.opacity.range.value else a.storage.range.value;
            const label = std.fmt.bufPrintSentinel(&buffer, "{d:.0}%", .{value}, 0) catch unreachable;
            c.text(surface.x + surface.w - 58, 214, label, theme.ink);
            c.text(260, 283, "0%", theme.muted);
            c.text(surface.x + surface.w - 58, 283, "100%", theme.muted);
        }
        const focused = switch (a.focus) {
            .catalog => row(a.page),
            .appearance => a.themeRect(),
            .specimen => a.specimen(),
        };
        c.color(theme.ink);
        if (!((a.actionPage() or a.choicePage() or a.rangePage()) and a.focus == .specimen)) _ = s.SDL_RenderRect(c.renderer, &Canvas.rect(.{ .x = focused.x - 3, .y = focused.y - 3, .w = focused.w + 6, .h = focused.h + 6 }));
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
            if (kinds[a.page] == .radio_group and !a.quality.click(a.specimen(), x, y)) return;
            if (kinds[a.page] == .checkbox_group and !a.overlays.click(a.specimen(), x, y)) return;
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
                .radio_group, .checkbox_group, .slider, .meter => {},
            }
        }
    }

    fn key(a: *App, code: s.SDL_Keycode, shift: bool) void {
        if (code == s.SDLK_TAB) {
            a.button.down = false;
            if (kinds[a.page] == .checkbox_group and a.focus == .specimen and a.overlays.move(!shift, false)) return;
            a.focus = @fromBackingInt(@intCast((@as(usize, @backingInt(a.focus)) + (if (shift) @as(usize, 2) else 1)) % 3));
            if (a.focus == .specimen and !a.interactive()) a.focus = if (shift) .catalog else .appearance;
            if (a.focus == .specimen and kinds[a.page] == .checkbox_group) {
                a.overlays.cursor = if (shift) a.overlays.options.len - 1 else 0;
                if (a.overlays.options[a.overlays.cursor].disabled) _ = a.overlays.move(!shift, true);
            }
            return;
        }
        const back = code == s.SDLK_LEFT or code == s.SDLK_UP;
        if (a.focus == .specimen and kinds[a.page] == .slider) {
            const current = a.opacity.range.value;
            const step = a.opacity.step;
            a.opacity.set(switch (code) {
                s.SDLK_LEFT, s.SDLK_DOWN => current - step,
                s.SDLK_RIGHT, s.SDLK_UP => current + step,
                s.SDLK_HOME => a.opacity.range.min,
                s.SDLK_END => a.opacity.range.max,
                s.SDLK_PAGEUP => current + 10 * step,
                s.SDLK_PAGEDOWN => current - 10 * step,
                else => return,
            });
            return;
        }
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
                .radio_group => {
                    if (activate) _ = a.quality.activate(a.quality.cursor) else _ = a.quality.move(!back, true);
                },
                .checkbox_group => {
                    if (activate) _ = a.overlays.activate(a.overlays.cursor) else _ = a.overlays.move(!back, true);
                },
                .progress, .badge, .slider, .meter => {},
            },
        }
    }

    fn interactive(a: App) bool {
        return switch (kinds[a.page]) {
            .progress, .badge, .meter => false,
            .slider => !a.opacity.disabled,
            .button => !a.button.disabled,
            .toggle => !a.bold.disabled,
            .toggle_group => a.alignment.focusable(),
            .checkbox_group => a.overlays.focusable(),
            .radio_group => a.quality.focusable(),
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
        access.chez_value_handler(setValue);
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
            .radio_group => app.quality.node(),
            .checkbox_group => app.overlays.node(),
            .slider => app.opacity.node(focused),
            .meter => app.storage.node(),
            .switch_control => control("Show guides", focused, app.toggle.checked),
            .checkbox => control("Snap to grid", focused, app.checkbox.checked),
            else => .{ .name = kinds[app.page].title(), .role = .group, .disabled = false, .focused = false },
        };
        const changed = a.page != app.page;
        if (changed) {
            if (a.specimen) |old| access.remove(a.tree.window, old);
            a.page = app.page;
            a.specimen = access.add(a.tree.window, info, control_id);
        }
        access.update(a.specimen.?, info);
        const count = switch (kinds[app.page]) {
            .toggle_group => app.alignment.items.len,
            .radio_group => app.quality.options.len,
            .checkbox_group => app.overlays.options.len,
            else => 0,
        };
        for (0..count) |i| {
            const child = switch (kinds[app.page]) {
                .toggle_group => app.alignment.child(i, focused),
                .radio_group => app.quality.child(i, focused),
                .checkbox_group => app.overlays.child(i, focused),
                else => unreachable,
            };
            if (changed) a.children[i] = access.add(a.specimen.?, child, @intCast(control_id + 1 + i)) else access.update(a.children[i], child);
        }
    }
    fn setValue(ptr: *anyopaque, id: c_uint, value: f64) callconv(.c) void {
        const app: *App = @ptrCast(@alignCast(ptr));
        if (id != control_id or kinds[app.page] != .slider) return;
        app.opacity.set(value);
        var event = std.mem.zeroes(s.SDL_Event);
        event.type = s.SDL_EVENT_USER;
        _ = s.SDL_PushEvent(&event);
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
        } else if (app.choicePage() and id > control_id) {
            const i = id - control_id - 1;
            const applied = if (kinds[app.page] == .radio_group) app.quality.activate(i) else app.overlays.activate(i);
            if (!applied) return false;
            app.focus = .specimen;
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
    var quality = [_]ui.ChoiceOption{ .{ .label = "Full resolution", .checked = true }, .{ .label = "Proxy media", .disabled = true }, .{ .label = "Half resolution" } };
    var overlays = [_]ui.ChoiceOption{ .{ .label = "Safe margins", .checked = true }, .{ .label = "Tracking points", .disabled = true }, .{ .label = "Grid lines" } };
    var app: App = .{ .width = w, .height = h, .alignment = .{ .name = "Alignment", .items = &items }, .quality = ui.RadioGroup.init("Playback quality", &quality), .overlays = ui.CheckboxGroup.init("Viewer overlays", &overlays) };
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
    const hand = s.SDL_CreateSystemCursor(s.SDL_SYSTEM_CURSOR_POINTER);
    defer s.SDL_DestroyCursor(hand);
    var previous = s.SDL_GetTicks();
    var dirty = true;
    var last_present: u64 = 0;
    var last_hand = false;
    var last_row: ?usize = null;
    const trace_frames = s.SDL_getenv("CHEZUI_TRACE_FRAMES") != null;
    const motion = s.SDL_getenv("CHEZUI_REDUCED_MOTION");
    app.reduced_motion = motion != null and std.mem.eql(u8, std.mem.span(motion), "1");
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
        if (capture and args.len >= 9 and std.mem.eql(u8, args[8], "hover")) {
            const box = app.specimen();
            app.pointer_x = box.x + 15;
            app.pointer_y = box.y + box.h - 15;
            app.reduced_motion = true;
        }
        const clickable = app.pointer(app.pointer_x, app.pointer_y);
        if (hand != null and last_hand != clickable) {
            _ = s.SDL_SetCursor(if (clickable) hand else s.SDL_GetDefaultCursor());
            last_hand = clickable;
        }
        const hover_row: ?usize = for (0..kinds.len) |i| {
            if (App.row(i).contains(app.pointer_x, app.pointer_y)) break i;
        } else null;
        dirty = dirty or hover_row != last_row;
        last_row = hover_row;
        const now = s.SDL_GetTicks();
        const before = app.hover;
        const animating = app.animate(now - previous);
        dirty = dirty or !std.mem.eql(f32, &before, &app.hover);
        previous = now;
        const present = dirty and (capture or last_present == 0 or now - last_present >= 16);
        if (present) app.draw(canvas);
        if (capture) {
            const frame = s.SDL_RenderReadPixels(renderer, null) orelse return sdlError();
            defer s.SDL_DestroySurface(frame);
            if (!s.SDL_SavePNG(frame, args[2].ptr)) return sdlError();
            std.debug.print("Captured {d}x{d}: {s}\n", .{ pw, ph, args[2] });
            return;
        }
        if (present) {
            if (!s.SDL_RenderPresent(renderer)) return sdlError();
            if (trace_frames) std.debug.print("present {d}\n", .{now});
            if (accessibility) |*a| a.sync(&app, s.SDL_GetWindowFlags(window) & s.SDL_WINDOW_INPUT_FOCUS != 0);
            dirty = false;
            last_present = now;
        }
        var event: s.SDL_Event = undefined;
        if (animating or dirty) {
            if (accessibility != null and accessibility.?.tree.available) access.chez_atspi_dispatch();
            if (!s.SDL_WaitEventTimeout(&event, 12)) continue;
        } else if (accessibility == null or !accessibility.?.tree.available) {
            if (!s.SDL_WaitEvent(&event)) return sdlError();
        } else while (true) {
            access.chez_atspi_dispatch();
            if (s.SDL_WaitEventTimeout(&event, 32)) break;
        }
        if (!animating) previous = s.SDL_GetTicks();
        dirty = dirty or switch (event.type) {
            s.SDL_EVENT_WINDOW_EXPOSED, s.SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED, s.SDL_EVENT_WINDOW_DISPLAY_SCALE_CHANGED, s.SDL_EVENT_WINDOW_FOCUS_GAINED, s.SDL_EVENT_WINDOW_FOCUS_LOST, s.SDL_EVENT_USER, s.SDL_EVENT_KEY_DOWN, s.SDL_EVENT_KEY_UP, s.SDL_EVENT_MOUSE_BUTTON_DOWN, s.SDL_EVENT_MOUSE_BUTTON_UP => true,
            else => false,
        };
        switch (event.type) {
            s.SDL_EVENT_MOUSE_MOTION => if (s.SDL_ConvertEventToRenderCoordinates(renderer, &event)) {
                _ = app.pointer(@intFromFloat(@floor(event.motion.x)), @intFromFloat(@floor(event.motion.y)));
                if (kinds[app.page] == .slider) {
                    const old = app.opacity.range.value;
                    app.opacity.drag(app.specimen(), app.pointer_x);
                    dirty = dirty or old != app.opacity.range.value;
                }
            },
            s.SDL_EVENT_WINDOW_MOUSE_LEAVE => {
                _ = app.pointer(-1, -1);
            },
            s.SDL_EVENT_QUIT => return,
            s.SDL_EVENT_KEY_DOWN => if (!event.key.repeat or (kinds[app.page] == .slider and app.focus == .specimen and event.key.key != s.SDLK_TAB)) app.key(event.key.key, event.key.mod & s.SDL_KMOD_SHIFT != 0),
            s.SDL_EVENT_KEY_UP => app.keyUp(event.key.key),
            s.SDL_EVENT_WINDOW_FOCUS_LOST => {
                app.button.down = false;
                app.opacity.dragging = false;
                _ = s.SDL_CaptureMouse(false);
            },
            s.SDL_EVENT_MOUSE_BUTTON_DOWN => if (event.button.button == s.SDL_BUTTON_LEFT and kinds[app.page] == .button) {
                if (s.SDL_ConvertEventToRenderCoordinates(renderer, &event) and app.specimen().contains(@intFromFloat(@floor(event.button.x)), @intFromFloat(@floor(event.button.y)))) {
                    app.button.begin();
                    app.focus = .specimen;
                }
            } else if (event.button.button == s.SDL_BUTTON_LEFT and kinds[app.page] == .slider and s.SDL_ConvertEventToRenderCoordinates(renderer, &event)) {
                if (app.opacity.begin(app.specimen(), @intFromFloat(event.button.x), @intFromFloat(event.button.y))) {
                    app.focus = .specimen;
                    _ = s.SDL_CaptureMouse(true);
                }
            },
            s.SDL_EVENT_MOUSE_BUTTON_UP => if (event.button.button == s.SDL_BUTTON_LEFT) {
                if (s.SDL_ConvertEventToRenderCoordinates(renderer, &event)) {
                    if (app.opacity.dragging) app.opacity.drag(app.specimen(), @intFromFloat(event.button.x)) else app.click(@intFromFloat(@floor(event.button.x)), @intFromFloat(@floor(event.button.y)));
                }
                if (app.opacity.dragging) {
                    app.opacity.dragging = false;
                    _ = s.SDL_CaptureMouse(false);
                }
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

test "pointer affordance fades between enabled rows without moving keyboard focus" {
    var choices = [_]ui.ChoiceOption{ .{ .label = "One" }, .{ .label = "Unavailable", .disabled = true }, .{ .label = "Three" } };
    var app = App{ .alignment = .{ .name = "Alignment", .items = &.{} }, .quality = ui.RadioGroup.init("Quality", &choices) };
    for (kinds, 0..) |kind, i| if (kind == .radio_group) {
        app.page = i;
        break;
    };
    const box = app.specimen();
    try std.testing.expect(app.pointer(box.x + 2, box.y + 2));
    try std.testing.expect(app.animate(60) and app.hover[0] == 0.5);
    try std.testing.expect(!app.pointer(box.x + 2, box.y + 46));
    try std.testing.expect(!app.animate(60) and app.hover[0] == 0);
    app.reduced_motion = true;
    try std.testing.expect(app.pointer(box.x + 2, box.y + 90));
    try std.testing.expect(!app.animate(0) and app.hover[2] == 1);
    try std.testing.expect(app.focus == .catalog and app.quality.cursor == 0 and !choices[2].checked);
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
