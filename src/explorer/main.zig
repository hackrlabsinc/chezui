const std = @import("std");
const backend = @import("chezui-sdl");
const s = backend.c;
const Canvas = backend.Canvas;
const ui = @import("chezui");
const Rect = ui.Rect;
const kinds = std.enums.values(ui.Component);
const access = @import("linux_access");

fn copyText(text: []const u8) void {
    if (text.len == 0) return;
    var buffer: [1024:0]u8 = undefined;
    const n = @min(text.len, buffer.len);
    @memcpy(buffer[0..n], text[0..n]);
    buffer[n] = 0;
    _ = s.SDL_SetClipboardText(&buffer);
}

/// Clipboard text that fits `buffer`. Single-line targets get line breaks and tabs as spaces.
fn clipboardText(buffer: []u8, multiline: bool) []const u8 {
    const raw = s.SDL_GetClipboardText() orelse return "";
    defer s.SDL_free(raw);
    const text = std.mem.span(raw);
    var n: usize = 0;
    for (text) |b| {
        if (n == buffer.len) break;
        if (b == '\r') continue;
        buffer[n] = if (b == '\t' or (b == '\n' and !multiline)) ' ' else if (b < 32 and b != '\n') continue else b;
        n += 1;
    }
    // Never split a UTF-8 sequence at the truncation point.
    while (n > 0 and !std.unicode.utf8ValidateSlice(buffer[0..n])) n -= 1;
    return buffer[0..n];
}

/// Command palette layout, after Coss: a borderless search row, a padded result
/// list, and a footer of keyboard hints, each separated by a full-width divider.
const CommandLayout = struct {
    const search_h = 48;
    const list_pad = 6;
    const row_h = 36;
    const rows = 3;
    const footer_h = 40;
    const height = search_h + 1 + list_pad * 2 + rows * row_h + 1 + footer_h;

    /// 0 is the search field; 1... are result rows.
    fn control(r: Rect, i: usize) Rect {
        if (i == 0) return .{ .x = r.x + 8, .y = r.y + 4, .w = r.w - 16, .h = search_h - 8 };
        return .{ .x = r.x + list_pad + 2, .y = r.y + search_h + 1 + list_pad + @as(i32, @intCast(i - 1)) * row_h, .w = r.w - 2 * (list_pad + 2), .h = row_h };
    }
    fn divider(r: Rect, y: i32) Rect {
        return .{ .x = r.x, .y = y, .w = r.w, .h = 1 };
    }
};

const clip_names = [_][:0]const u8{ "Interview A", "Interview B", "Wide shot", "Cutaway", "Room tone", "Opening titles", "B-roll street", "Closing card" };
const clip_lengths = [_][:0]const u8{ "04:32", "03:58", "00:47", "00:12", "00:30", "00:08", "01:16", "00:05" };
const clip_properties = [_]ui.PropertyList.Entry{
    .{ .label = "Duration", .value = "00:04:32:00" },
    .{ .label = "Resolution", .value = "3840 × 2160" },
    .{ .label = "Frame rate", .value = "24 fps" },
    .{ .label = "Codec", .value = "H.264" },
    .{ .label = "Audio", .value = "Stereo, 48 kHz" },
};

/// Procedural thumbnails: a soft vertical gradient per clip, so the specimen exercises image drawing.
fn makeThumbnails(renderer: *s.SDL_Renderer, out: []?*s.SDL_Texture) void {
    const w = 64;
    const h = 36;
    var pixels: [w * h * 4]u8 = undefined;
    for (out, 0..) |*slot, n| {
        const hue: f32 = @as(f32, @floatFromInt(n)) / @as(f32, @floatFromInt(out.len));
        for (0..h) |y| for (0..w) |x| {
            const fy = @as(f32, @floatFromInt(y)) / h;
            const fx = @as(f32, @floatFromInt(x)) / w;
            const i = (y * w + x) * 4;
            pixels[i] = @intFromFloat(60 + 120 * (0.5 + 0.5 * @sin(6.28 * hue)) * (1 - fy * 0.6));
            pixels[i + 1] = @intFromFloat(60 + 100 * (0.5 + 0.5 * @sin(6.28 * hue + 2.1)) * (1 - fy * 0.5) + 20 * fx);
            pixels[i + 2] = @intFromFloat(70 + 110 * (0.5 + 0.5 * @sin(6.28 * hue + 4.2)) * (1 - fy * 0.4));
            pixels[i + 3] = 255;
        };
        slot.* = backend.texture(renderer, w, h, &pixels) catch null;
    }
}

const demo_today = ui.Date{ .year = 2026, .month = 11, .day = 26 };

const PressTarget = struct {
    zone: enum { none, catalog, appearance, label, specimen, popup, menu_item, month_button, day, dialog, dialog_control, backdrop },
    index: u64 = 0,
};

/// The Menu specimen's on/off item, Snap to markers, after its three actions.
var marker_checks = [_]?bool{ null, null, null, true };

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
    commands: ui.Command(3) = ui.Command(3).init("Command palette", &.{ .{ .label = "Add marker" }, .{ .label = "Remove marker" }, .{ .label = "Clear markers" } }) catch unreachable,
    command_trigger: ui.Button = .{ .label = "Find command" },
    scroll: ui.ScrollArea = .{ .rows = &.{ "Scene 01", "Scene 02", "Scene 03", "Scene 04", "Scene 05", "Scene 06", "Scene 07", "Scene 08" } },
    sidebar: ui.Sidebar = .{ .labels = &.{ "Video", "Dialogue", "Music" } },
    table: ui.Table(3) = .{ .headers = .{ "Clip", "Track", "Duration" }, .rows = &.{ .{ "Interview A", "Video", "04:32" }, .{ "Room tone", "Audio", "00:48" }, .{ "Opening titles", "Overlay", "00:12" } } },
    actions_menu: ui.Menu = .{ .labels = &.{ "Add marker", "Remove marker", "Clear markers", "Snap to markers" }, .checked = &marker_checks },
    context_hold: ?struct { x: i32, y: i32, deadline: u64 } = null,
    held_open: bool = false,
    applied_action: [:0]const u8 = "Timeline actions",
    // A fixed "today" keeps the explorer and its captures deterministic.
    calendar: ui.Calendar = .{ .cursor = demo_today, .today = demo_today },
    date_picker: ui.DatePicker = .{ .calendar = .{ .cursor = demo_today, .today = demo_today } },
    date_hover: ?ui.Date = null,
    clips: ui.ListBox = .{ .name = "Clips", .selected = 0, .list = .{ .item_height = 52, .padding = 4, .count = clip_names.len } },
    clip_hover: ?usize = null,
    thumbnails: [clip_names.len]?*s.SDL_Texture = @splat(null),
    date_name: [40]u8 = undefined,
    floating_page: ?usize = null,
    floating: ui.Popover = .{},
    tip: ui.Tooltip = .{ .text = "Zoom to fit the sequence" },
    preview: ui.PreviewCard = .{ .name = "Interview A", .detail = "24 fps  /  Camera 02" },
    toast: ui.Toast = .{ .message = "Timeline marker added" },
    hint_dismissed: bool = false,
    otp: ui.OtpField(6) = .{},
    drawer: ui.Drawer = ui.Drawer.init("Track settings"),
    hint: ui.HoverIntent = .{},
    date_pop: ui.Popover = .{},
    export_bar: ui.Transition = .{ .value = 0.62, .from = 0.62, .target = 0.62 },
    export_target: f32 = 0.62,
    export_next: u64 = 0,
    drawer_trigger: ui.Button = .{ .label = "Track settings" },
    tools: ui.Toolbar = .{ .name = "Marker tools", .items = &.{ .{ .label = "Add" }, .{ .label = "Remove" }, .{ .label = "Reset" } } },
    trail: ui.Breadcrumb = ui.Breadcrumb.init(&.{ "Projects", "Interview", "Sequence" }) catch unreachable,
    paging: ui.Pagination = .{ .pages = 3 },
    page_focus: usize = 0,

    loading_tick: u64 = 0,
    shortcut: ui.Kbd = .{ .keys = &.{ "Ctrl", "K" }, .spoken = "Control plus K" },
    avatar: ui.Avatar = .{ .name = "Maya Chen", .initials = "MC" },
    alert: ui.Alert = .{ .title = "Clip offline", .description = "Locate the source file to resume playback." },
    sheet: ui.Sheet = ui.Sheet.init("Viewer inspector", .right),
    sheet_trigger: ui.Button = .{ .label = "Open inspector" },
    settings: ui.Dialog = .{ .title = "Viewer settings" },
    clear_alert: ui.AlertDialog = ui.AlertDialog.init("Clear timeline markers?", "This removes all markers from the timeline.", "Clear markers"),
    clear_trigger: ui.Button = .{ .label = "Clear markers" },
    has_markers: bool = true,
    pressed_modal: ?usize = null,
    settings_trigger: ui.Button = .{ .label = "Edit settings" },
    guides: ui.Toggle = .{ .label = "Show safe margins" },
    done: ui.Button = .{ .label = "Done" },
    clip: ui.Combobox(4, 256) = ui.Combobox(4, 256).init("Source clip", &.{ .{ .label = "Wide shot" }, .{ .label = "Interview A" }, .{ .label = "Interview B" }, .{ .label = "Cutaway" } }) catch unreachable,
    marker: ui.Autocomplete(4, 256) = ui.Autocomplete(4, 256).init("Marker label", &.{ .{ .label = "Scene change" }, .{ .label = "Scene end" }, .{ .label = "Dialogue" }, .{ .label = "Music cue" } }, "") catch unreachable,
    browsing_suggestions: bool = false,
    preview_scale: ui.Select = ui.Select.init("Preview resolution", &.{ .{ .label = "Full" }, .{ .label = "Proxy", .disabled = true }, .{ .label = "Half" }, .{ .label = "Quarter" } }) catch unreachable,
    preset: ui.Form(256, 2) = .{
        .name = "Create preset",
        .fieldset = .{ .legend = .{ .text = "Export preset" }, .fields = .{ .{ .label = .{ .text = "Preset name" }, .required = true, .missing = "Name this preset." }, .{ .label = .{ .text = "File format" }, .required = true, .missing = "Enter a file format." } } },
        .button = .{ .label = "Create preset" },
    },
    saved_preset: ?[2]ui.Input(256) = null,
    credits: ui.Fieldset(256, 2) = .{
        .legend = .{ .text = "Clip credits" },
        .fields = .{ .{ .label = .{ .text = "Director" }, .editor = ui.Input(256).init("Maya Chen") catch unreachable }, .{ .label = .{ .text = "Editor" }, .editor = ui.Input(256).init("Alex Reed") catch unreachable } },
    },
    export_name: ui.Field(256) = .{ .label = .{ .text = "Export name" }, .required = true, .missing = "Enter a name for this export.", .hint = "Leave off the file extension." },
    filter: ui.InputGroup(256) = ui.InputGroup(256).init("Filter clips", "Interview", "Clear") catch unreachable,
    frames: ui.NumberField = ui.NumberField.init("Frame offset", -120, 120, 12, 2) catch unreachable,
    field: ui.Input(256) = ui.Input(256).init("Rough cut") catch unreachable,
    notes: ui.Textarea(4096) = ui.Textarea(4096).init("Hold on the wide shot.\nCut to the interview.") catch unreachable,
    /// The Icon page: a search over every Lucide icon, shown in a virtual grid.
    icon_query: ui.Input(256) = .{},
    /// Indexes into `ui.Icon.lucide.all` that match the search, rebuilt when it changes.
    icon_matches: [ui.Icon.lucide.all.len]u16 = undefined,
    icon_revision: ?u32 = null,
    icon_grid: ui.VirtualList = .{ .item_height = 80, .min_item_width = 96 },
    /// Each name's fitted length at `icon_label_width`, or `unfitted`.
    icon_labels: [ui.Icon.lucide.all.len]u8 = @splat(unfitted),
    icon_label_width: i32 = 0,
    icon_hover: ?usize = null,
    copied_icon: ?usize = null,
    /// The Dock page: three panels to drag around and resize.
    dock: ui.Dock = dock_start,
    dock_press: ?DockPress = null,
    dock_drop: ?ui.Dock.Drop = null,
    dock_divider: ?ui.Dock.Divider = null,
    dock_focus: ui.Dock.Panel = 0,
    keyboard_focus: bool = true,
    first_row: usize = 0,
    tabs: ui.Tabs = ui.Tabs.init("Clip inspector", &.{ .{ .label = "Video" }, .{ .label = "Audio" }, .{ .label = "Metadata" } }) catch unreachable,
    panel_focus: bool = false,
    export_sections: [2]ui.Collapsible = .{ .{ .label = "Video" }, .{ .label = "Audio" } },
    clip_details: [1]ui.Collapsible = .{.{ .label = "Clip metadata" }},
    header_index: usize = 0,
    in_body: bool = false,
    details: [3]ui.Toggle = .{ .{ .label = "Include video", .pressed = true }, .{ .label = "Include audio", .pressed = true }, .{ .label = "Show timecode" } },
    opacity: ui.Slider = .{ .label = "Clip opacity", .range = .{ .value = 65 }, .step = 5 },
    shadows: ui.ColorWheel = .{ .label = "Shadows", .x = 0.3, .y = -0.2 },
    tone: ui.Curve = blk: {
        var curve = ui.Curve{};
        _ = curve.add(0.25, 0.18);
        _ = curve.add(0.75, 0.84);
        break :blk curve;
    },
    curve_editor: ui.CurveEditor = .{ .label = "Contrast curve" },
    storage: ui.Meter = .{ .label = "Cache usage", .range = .{ .value = 72 } },
    hover: [3]f32 = .{ 0, 0, 0 },
    hovered: ?usize = null,
    pointer_x: i32 = -1,
    pointer_y: i32 = -1,
    reduced_motion: bool = false,
    window_controls: ui.WindowControls = .{},
    /// Modifier keys held during the current key event.
    mods: u16 = 0,
    /// A pointer press in a text field that dragging extends into a selection.
    text_drag: bool = false,
    /// Where the current left-button press began, or null when no press is in progress.
    press_target: ?PressTarget = null,

    const panel_titles = [_][:0]const u8{ "Frame size", "Sample rate", "Source file" };
    const panel_values = [_][:0]const u8{ "3840 × 2160", "48,000 Hz", "interview-01.mov" };
    const icon_size = 24;
    const unfitted = std.math.maxInt(u8);

    const dock_titles = [_][:0]const u8{ "Media", "Viewer", "Timeline" };
    const dock_start = blk: {
        var dock = ui.Dock.parse("c0.580(r0.340(0,1),2)", dock_titles.len) catch unreachable;
        dock.min = @splat(.{ 96, 72 });
        break :blk dock;
    };

    /// A press on a panel's title, which becomes a move once the pointer travels,
    /// or on the gap between panels.
    const DockPress = union(enum) {
        panel: struct { panel: ui.Dock.Panel, x: i32, y: i32, moving: bool },
        divider: ui.Dock.Divider,
    };

    /// The part of panel `p` that picks it up: its title, and the grip beside it.
    fn dockTitle(a: *const App, p: ui.Dock.Panel) Rect {
        const panel = a.dock.layout(a.specimen())[p];
        return .{ .x = panel.x, .y = panel.y, .w = @min(panel.w, 140), .h = 34 };
    }

    fn dockTitleAt(a: *const App, x: i32, y: i32) ?ui.Dock.Panel {
        for (0..dock_titles.len) |i| if (a.dock.shown(@intCast(i)) and a.dockTitle(@intCast(i)).contains(x, y)) return @intCast(i);
        return null;
    }

    /// The panel whose title row is under (x, y): pointing anywhere along it shows
    /// the grip and the close button.
    fn dockRowAt(a: *const App, x: i32, y: i32) ?ui.Dock.Panel {
        const panels = a.dock.layout(a.specimen());
        for (0..dock_titles.len) |i| {
            const panel = panels[i];
            if (a.dock.shown(@intCast(i)) and (Rect{ .x = panel.x, .y = panel.y, .w = panel.w, .h = 36 }).contains(x, y)) return @intCast(i);
        }
        return null;
    }

    /// The panel whose close button is under (x, y).
    fn dockCloseAt(a: *const App, x: i32, y: i32) ?ui.Dock.Panel {
        const panels = a.dock.layout(a.specimen());
        for (0..dock_titles.len) |i| if (a.dock.shown(@intCast(i)) and ui.Dock.closeRect(panels[i]).contains(x, y)) return @intCast(i);
        return null;
    }

    fn drawDock(a: *const App, c: Canvas, theme: ui.Theme) void {
        const r = a.specimen();
        const panels = a.dock.frames(r);
        const moving: ?ui.Dock.Panel = if (a.dock_press) |press| switch (press) {
            .panel => |held| if (held.moving) held.panel else null,
            .divider => null,
        } else null;
        for (dock_titles, 0..) |title, i| {
            const p: ui.Dock.Panel = @intCast(i);
            if (!a.dock.shown(p)) continue;
            const panel = panels[p];
            if (a.focus == .specimen and a.keyboard_focus and a.dock_focus == p) c.rounded(.{ .x = panel.x - 2, .y = panel.y - 2, .w = panel.w + 4, .h = panel.h + 4 }, ui.Dock.radius + 2, theme.ring);
            var face = c;
            // The panel being moved fades back, so the drop preview reads above it.
            if (moving == p) face.opacity *= 0.5;
            face.rounded(panel, ui.Dock.radius, ui.blend(theme.panel, theme.background, 0.45));
            a.dock.drawGrip(face, p, panel.x + 12, panel.y + 9, theme);
            face.text(panel.x + 14 + a.dock.titleShift(p), panel.y + 9, title, if (a.dockTitle(p).contains(a.pointer_x, a.pointer_y) or moving == p) theme.ink else theme.muted);
            const close = ui.Dock.closeRect(panel);
            if (a.dock.count() > 1) a.dock.drawClose(face, p, close, close.contains(a.pointer_x, a.pointer_y), theme);
        }
        if (a.dock_divider) |divider| ui.Dock.drawDivider(c, a.dock.dividerRect(a.dock.rects(r), divider), a.dock.axis(divider), theme);
        if (a.dock_drop) |drop| ui.Dock.drawDrop(c, a.dock.previewRect(r, drop), theme);
    }

    /// Follows the pointer: hovering titles and gaps, or moving and resizing panels
    /// while pressed. Returns whether anything visible changed.
    fn dockPointer(a: *App) bool {
        const r = a.specimen();
        const x = a.pointer_x;
        const y = a.pointer_y;
        if (a.dock_press) |*press| switch (press.*) {
            .panel => |*held| {
                if (!held.moving and @abs(x - held.x) + @abs(y - held.y) > 4) held.moving = true;
                if (!held.moving) return false;
                const drop = a.dock.dropAt(r, held.panel, x, y);
                const changed = !std.meta.eql(drop, a.dock_drop);
                a.dock_drop = drop;
                return changed;
            },
            .divider => |divider| {
                a.dock.resize(r, divider, x, y);
                return true;
            },
        };
        const divider = a.dock.dividerAt(r, x, y);
        const title_row = if (divider == null) a.dockRowAt(x, y) else null;
        const changed = !std.meta.eql(divider, a.dock_divider);
        a.dock_divider = divider;
        // The close button brightens under the pointer, so motion along the row redraws.
        return a.dock.hoverTitle(title_row) or changed or title_row != null;
    }

    /// Starts moving a panel by its title, or resizing by a gap. Returns whether it did.
    fn dockPress(a: *App, x: i32, y: i32) bool {
        const r = a.specimen();
        if (a.dock.dividerAt(r, x, y)) |divider| {
            a.dock_press = .{ .divider = divider };
            return true;
        }
        if (a.dockCloseAt(x, y)) |p| {
            _ = a.dock.hide(r, p);
            a.dockFocusShown();
            return true;
        }
        if (a.dockTitleAt(x, y)) |p| {
            a.dock_press = .{ .panel = .{ .panel = p, .x = x, .y = y, .moving = false } };
            a.dock_focus = p;
            return true;
        }
        for (a.dock.layout(r)[0..dock_titles.len], 0..) |panel, i| if (panel.contains(x, y)) {
            a.dock_focus = @intCast(i);
        };
        return false;
    }

    fn dockRelease(a: *App) void {
        if (a.dock_press) |press| switch (press) {
            .panel => |held| if (held.moving) if (a.dock_drop) |drop| a.dock.move(a.specimen(), held.panel, drop),
            .divider => {},
        };
        a.dock_press = null;
        a.dock_drop = null;
    }

    /// The panel being moved, whose grip stays shown.
    fn dockHeld(a: *const App) ?ui.Dock.Panel {
        const press = a.dock_press orelse return null;
        return if (press == .panel) press.panel.panel else null;
    }

    /// Keeps keyboard focus on a panel that's shown.
    fn dockFocusShown(a: *App) void {
        var p = a.dock_focus;
        for (0..dock_titles.len) |_| {
            if (a.dock.shown(p)) break;
            p = (p + 1) % @as(ui.Dock.Panel, dock_titles.len);
        }
        a.dock_focus = p;
    }

    /// Arrow keys move between panels; Shift and an arrow docks the focused panel
    /// along that edge, as dragging it there would. Delete hides the focused
    /// panel, and Insert shows the hidden ones where they were.
    fn dockKey(a: *App, code: s.SDL_Keycode, shift: bool) bool {
        if (code == s.SDLK_DELETE) {
            _ = a.dock.hide(a.specimen(), a.dock_focus);
            a.dockFocusShown();
            return true;
        }
        if (code == s.SDLK_INSERT) {
            for (0..dock_titles.len) |i| a.dock.show(a.specimen(), @intCast(i), .{ .target = null, .side = .right });
            return true;
        }
        const side: ui.Dock.Side = switch (code) {
            s.SDLK_LEFT => .left,
            s.SDLK_RIGHT => .right,
            s.SDLK_UP => .top,
            s.SDLK_DOWN => .bottom,
            else => return false,
        };
        if (shift) {
            a.dock.move(a.specimen(), a.dock_focus, .{ .target = null, .side = side });
        } else {
            const count: ui.Dock.Panel = dock_titles.len;
            const forward = side == .right or side == .bottom;
            // Hidden panels are skipped.
            for (0..count) |_| {
                a.dock_focus = if (forward) (a.dock_focus + 1) % count else (a.dock_focus + count - 1) % count;
                if (a.dock.shown(a.dock_focus)) break;
            }
        }
        return true;
    }

    /// The Icon page's grid of matching icons, below the search field.
    fn iconGrid(a: *const App) Rect {
        const top = 330;
        // Ends clear of the key hints at the bottom of the window.
        return .{ .x = 240, .y = top, .w = @min(608, a.width - 264), .h = @max(0, a.height - top - 64) };
    }

    /// Whether a Lucide name matches the search. Spaces match the names' dashes.
    fn iconMatches(a: *const App, name: []const u8) bool {
        const query = std.mem.trim(u8, a.icon_query.value(), " ");
        if (query.len == 0) return true;
        if (query.len > name.len) return false;
        var start: usize = 0;
        while (start + query.len <= name.len) : (start += 1) {
            const matched = for (query, 0..) |q, i| {
                const want = if (q == ' ') '-' else std.ascii.toLower(q);
                if (name[start + i] != want) break false;
            } else true;
            if (matched) return true;
        }
        return false;
    }

    /// Rebuilds the matching icons when the search has changed since the last call.
    fn refreshIcons(a: *App) void {
        if (a.icon_revision == a.icon_query.revision) return;
        a.icon_revision = a.icon_query.revision;
        var n: usize = 0;
        for (ui.Icon.lucide.all, 0..) |entry, i| {
            if (!a.iconMatches(entry.name)) continue;
            a.icon_matches[n] = @intCast(i);
            n += 1;
        }
        a.icon_grid.count = n;
        a.icon_grid.reset();
        a.icon_hover = null;
    }

    fn iconMatchList(a: *const App) []const u16 {
        return a.icon_matches[0..a.icon_grid.count];
    }

    /// The icon under (x, y), as an index into `ui.Icon.lucide.all`.
    fn iconAt(a: *const App, x: i32, y: i32) ?usize {
        if (kinds[a.page] != .icon) return null;
        const n = a.icon_grid.hit(a.iconGrid(), x, y) orelse return null;
        return a.iconMatchList()[n];
    }

    /// Copies the Zig expression for icon `i`, such as `ui.Icon.lucide.arrow_left`.
    fn copyIcon(a: *App, i: usize) void {
        var ident: [64]u8 = undefined;
        const name = ui.Icon.lucide.all[i].name;
        if (name.len > ident.len) return;
        for (name, 0..) |ch, j| ident[j] = if (ch == '-') '_' else ch;
        const id = ident[0..name.len];
        var text: [96]u8 = undefined;
        const expression = if (std.zig.isValidId(id))
            std.fmt.bufPrint(&text, "ui.Icon.lucide.{s}", .{id})
        else
            std.fmt.bufPrint(&text, "ui.Icon.lucide.@\"{s}\"", .{id});
        copyText(expression catch return);
        a.copied_icon = i;
    }

    fn drawIcons(a: *App, c: Canvas, theme: ui.Theme) void {
        const grid = a.iconGrid();
        var heading: [64]u8 = undefined;
        c.text(240, 298, std.fmt.bufPrint(&heading, "{d} icons from Lucide {s}", .{ a.icon_grid.count, ui.Icon.lucide.version }) catch "", theme.muted);
        if (a.copied_icon) |i| {
            var note: [96]u8 = undefined;
            const text = std.fmt.bufPrint(&note, "Copied {s}", .{ui.Icon.lucide.all[i].name}) catch "";
            c.text(grid.x + grid.w - c.measure(text), 298, text, theme.muted);
        }
        const clipped = c.clipTo(grid);
        defer clipped.unclip(c);
        const range = a.icon_grid.visible(grid);
        for (a.iconMatchList()[range[0]..range[1]], range[0]..) |i, n| {
            const entry = ui.Icon.lucide.all[i];
            const cell = a.icon_grid.itemRect(grid, n);
            if (a.icon_hover == i) clipped.rounded(.{ .x = cell.x + 2, .y = cell.y + 2, .w = cell.w - 4, .h = cell.h - 4 }, 8, theme.raised);
            clipped.icon(entry.icon, .{ .x = cell.x + @divTrunc(cell.w - icon_size, 2), .y = cell.y + 14, .w = icon_size, .h = icon_size }, theme.ink);
            var label: [72]u8 = undefined;
            const text = std.fmt.bufPrintSentinel(&label, "{s}", .{a.iconLabel(clipped, i, cell.w - 10)}, 0) catch "";
            clipped.centerSized(.{ .x = cell.x, .y = cell.y + 46, .w = cell.w, .h = 20 }, text, theme.muted, 11);
        }
        a.icon_grid.drawScrollbar(clipped, grid, theme);
    }

    /// The scrolling list on this page, if it has one, with where it's drawn.
    fn scrolledList(a: *App) ?struct { list: *ui.VirtualList, r: ui.Rect } {
        return switch (kinds[a.page]) {
            .icon => .{ .list = &a.icon_grid, .r = a.iconGrid() },
            .list_box => .{ .list = &a.clips.list, .r = a.specimen() },
            else => null,
        };
    }

    /// Icon `i`'s name, shortened to fit `width` at 11 points. Fitting measures text,
    /// so each name's fitted length is kept until the width changes.
    fn iconLabel(a: *App, c: Canvas, i: usize, width: i32) []const u8 {
        if (width != a.icon_label_width) {
            a.icon_labels = @splat(unfitted);
            a.icon_label_width = width;
        }
        const name = ui.Icon.lucide.all[i].name;
        if (a.icon_labels[i] == unfitted) {
            var buffer: [64]u8 = undefined;
            // fitText measures at 14 points.
            const fitted = ui.fitText(c, name, @divTrunc(width * 14, 11), &buffer);
            a.icon_labels[i] = @intCast(if (fitted.ptr == name.ptr) name.len else fitted.len - "…".len);
        }
        const kept = a.icon_labels[i];
        if (kept == name.len) return name;
        const Static = struct {
            var buffer: [64]u8 = undefined;
        };
        @memcpy(Static.buffer[0..kept], name[0..kept]);
        @memcpy(Static.buffer[kept..][0.."…".len], "…");
        return Static.buffer[0 .. kept + "…".len];
    }

    fn clearFilter(a: *App) void {
        a.filter.editor = .{};
        a.filter.focus = .entry;
        a.focus = .specimen;
    }

    fn submitPreset(a: *App) void {
        a.focus = .specimen;
        if (a.preset.submit()) |values| {
            a.saved_preset = .{ ui.Input(256).init(values[0]) catch unreachable, ui.Input(256).init(values[1]) catch unreachable };
        } else a.saved_preset = null;
    }
    fn suggestionPage(a: *const App) bool {
        return kinds[a.page] == .combobox or kinds[a.page] == .autocomplete;
    }
    fn suggestions(a: *App) *ui.Combobox(4, 256) {
        return if (kinds[a.page] == .autocomplete) &a.marker.control else &a.clip;
    }
    const page_labels = [_][:0]const u8{ "Page 1", "Page 2", "Page 3" };
    fn navAction(a: *App, i: usize) void {
        a.focus = .specimen;
        switch (kinds[a.page]) {
            .toolbar => {
                if (i >= a.tools.items.len) return;
                a.tools.focus = i;
                switch (i) {
                    0 => a.markers +|= 1,
                    1 => a.markers -|= 1,
                    else => a.markers = 0,
                }
            },
            .breadcrumb => {
                _ = a.trail.visit(i);
                if (a.trail.current == 0) a.focus = .catalog;
            },
            .pagination => {
                if (a.paging.select(i)) a.page_focus = i;
            },
            else => {},
        }
    }
    fn menuPage(a: *const App) bool {
        return kinds[a.page] == .menu or kinds[a.page] == .context_menu;
    }
    fn menuTrigger(a: *const App) ui.Button {
        return .{ .label = if (kinds[a.page] == .menu) "Actions" else "Timeline clip" };
    }
    fn chooseMenu(a: *App, i: usize) void {
        switch (i) {
            0 => a.markers +|= 1,
            1 => a.markers -|= 1,
            2 => a.markers = 0,
            3 => marker_checks[3] = !marker_checks[3].?,
            else => return,
        }
        a.applied_action = a.actions_menu.labels[i];
        a.actions_menu.anchor = null;
        a.focus = .specimen;
    }
    fn datePage(a: *const App) bool {
        return kinds[a.page] == .calendar or kinds[a.page] == .date_picker;
    }
    fn dateGrid(a: *App) *ui.Calendar {
        return if (kinds[a.page] == .calendar) &a.calendar else &a.date_picker.calendar;
    }
    /// The date picker's popover panel, aligned to the trigger's start edge as in Coss.
    fn datePopover(a: *App) Rect {
        const size = a.date_picker.popupSize();
        return a.date_pop.aligned(a.specimen(), a.viewport(), size[0], size[1], .start);
    }
    /// The calendar grid: the specimen itself, or the popover inset by 8 px.
    fn dateBounds(a: *App) Rect {
        if (kinds[a.page] == .calendar) return a.specimen();
        const p = a.datePopover();
        return .{ .x = p.x + 8, .y = p.y + 8, .w = p.w - 16, .h = p.h - 16 };
    }
    fn dateCommit(a: *App) void {
        if (kinds[a.page] == .calendar) a.calendar.select() else a.date_picker.commit();
    }
    fn floatingPage(a: *const App) bool {
        return switch (kinds[a.page]) {
            .popover, .tooltip, .preview_card, .toast => true,
            else => false,
        };
    }
    fn floatBounds(a: *const App) Rect {
        return a.floating.bounds(a.specimen(), a.viewport(), if (kinds[a.page] == .tooltip) 190 else 230, if (kinds[a.page] == .tooltip) 36 else 88);
    }
    fn floatTrigger(a: *const App) ui.Button {
        return .{ .label = switch (kinds[a.page]) {
            .toast => "Add marker",
            .tooltip => "Zoom to fit",
            .preview_card => "Interview A",
            .popover => "Clip details",
            else => unreachable,
        } };
    }
    fn floatVisible(a: *const App) bool {
        return switch (kinds[a.page]) {
            .popover => a.floating.opened,
            .toast => a.toast.visible(),
            .tooltip, .preview_card => !a.hint_dismissed and a.hint.open,
            else => false,
        };
    }
    fn floatActivate(a: *App) void {
        switch (kinds[a.page]) {
            .toast => {
                a.markers +|= 1;
                a.toast.show();
            },
            .popover => a.floating.toggle(),
            .preview_card, .tooltip => a.hint_dismissed = false,
            else => {},
        }
    }
    /// Pointer rests on the trigger, or on an open preview card.
    fn hintHovered(a: *const App) bool {
        return a.specimen().contains(a.pointer_x, a.pointer_y) or (kinds[a.page] == .preview_card and a.hint.open and a.floatBounds().contains(a.pointer_x, a.pointer_y));
    }
    fn toastRect(a: *const App) Rect {
        return .{ .x = a.width - 256, .y = a.height - 100, .w = 230, .h = 44 };
    }
    fn viewport(a: *const App) Rect {
        return .{ .x = 0, .y = 0, .w = a.width, .h = a.height };
    }
    fn modalPage(a: *const App) bool {
        return kinds[a.page] == .dialog or kinds[a.page] == .alert_dialog or kinds[a.page] == .sheet or kinds[a.page] == .drawer or kinds[a.page] == .command;
    }
    fn currentDialog(a: *App) *ui.Dialog {
        return if (kinds[a.page] == .command) &a.commands.dialog else if (kinds[a.page] == .alert_dialog) &a.clear_alert.dialog else if (kinds[a.page] == .drawer) &a.drawer.dialog else if (kinds[a.page] == .sheet) &a.sheet.dialog else &a.settings;
    }
    fn openDialog(a: *App) void {
        a.pressed_modal = null;
        if (kinds[a.page] == .command) a.commands.open() else if (kinds[a.page] == .alert_dialog) a.clear_alert.open() else a.currentDialog().open(0);
    }
    fn markerStatus(a: *const App) [:0]const u8 {
        return if (a.has_markers) "3 timeline markers" else "0 timeline markers";
    }
    fn modalBounds(a: *App) Rect {
        if (kinds[a.page] == .command) return a.commands.dialog.bounds(a.viewport(), 440, CommandLayout.height);
        if (kinds[a.page] == .drawer) return a.drawer.bounds(a.viewport());
        if (kinds[a.page] == .sheet) return a.sheet.bounds(a.viewport());
        if (kinds[a.page] == .alert_dialog) return a.currentDialog().bounds(a.viewport(), 388, 160);
        return a.currentDialog().bounds(a.viewport(), 352, 166);
    }
    fn dialogControl(a: *App, i: usize) Rect {
        const r = a.modalBounds();
        if (kinds[a.page] == .command) return CommandLayout.control(r, i);
        if (kinds[a.page] == .drawer) {
            const bottom = r.y + r.h - ui.Drawer.overhang;
            return if (i == 0) .{ .x = r.x + 22, .y = r.y + 54, .w = 168, .h = 36 } else .{ .x = r.x + r.w - 106, .y = bottom - 58, .w = 84, .h = 36 };
        }
        if (kinds[a.page] == .alert_dialog) return .{ .x = r.x + r.w - if (i == 0) @as(i32, 234) else 138, .y = r.y + r.h - 58, .w = if (i == 0) 86 else 116, .h = 36 };
        return if (i == 0) .{ .x = r.x + 22, .y = r.y + 54, .w = 168, .h = 36 } else .{ .x = r.x + r.w - 106, .y = r.y + r.h - 58, .w = 84, .h = 36 };
    }
    fn dismissDialog(a: *App) void {
        a.pressed_modal = null;
        a.currentDialog().close();
        a.focus = .specimen;
    }
    fn dialogAction(a: *App, i: usize) void {
        if (kinds[a.page] == .command) {
            if (i > 0) if (a.commands.execute(i - 1)) |command| a.chooseMenu(command);
            return;
        }
        if (kinds[a.page] == .alert_dialog) {
            if (a.clear_alert.choose(if (i == 0) .cancel else .confirm)) a.has_markers = false;
            a.focus = .specimen;
            return;
        }
        a.currentDialog().focus = i;
        if (i == 0) a.guides.activate() else a.dismissDialog();
    }
    fn pointer(a: *App, x: i32, y: i32) bool {
        a.pointer_x = x;
        a.pointer_y = y;
        if (a.currentDialog().opened) {
            a.hovered = for (0..if (kinds[a.page] == .command) a.commands.query.control.count + 1 else @as(usize, 2)) |i| {
                if (a.dialogControl(i).contains(x, y)) break i;
            } else null;
            return a.hovered != null;
        }
        a.hovered = switch (kinds[a.page]) {
            .autocomplete, .combobox => if (a.specimen().contains(x, y)) 0 else if (a.suggestions().view().hit(a.suggestions().popup(a.specimen(), a.height - 8), x, y) != null) 1 else null,
            .select => if (a.specimen().contains(x, y)) 0 else if (a.preview_scale.hit(a.preview_scale.popup(a.specimen(), a.height - 8), x, y) != null) 1 else null,
            .fieldset => a.credits.hit(a.specimen(), x, y),
            .form => if (a.preset.buttonRect(a.specimen()).contains(x, y)) 2 else a.preset.fieldset.hit(a.specimen(), x, y),
            .input_group => if (a.filter.actionRect(a.specimen()).contains(x, y)) 0 else null,
            .number_field => for ([_]bool{ false, true }, 0..) |up, i| {
                if (!a.frames.button(up).disabled and ui.NumberField.stepRect(a.specimen(), up).contains(x, y)) break i;
            } else null,
            .tabs => a.tabs.hit(a.specimen(), x, y),
            .accordion, .collapsible => a.hitDisclosure(x, y),
            .radio_group => a.quality.hit(a.specimen(), x, y),
            .checkbox_group => a.overlays.hit(a.specimen(), x, y),
            else => if (a.interactive() and a.specimen().contains(x, y)) 0 else null,
        };
        if (a.hovered != null or a.themeRect().contains(x, y)) return true;
        for (0..kinds.len) |i| if (a.row(i).contains(x, y)) return true;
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

    fn actionPage(a: *const App) bool {
        return switch (kinds[a.page]) {
            .button, .toggle, .toggle_group => true,
            else => false,
        };
    }

    /// Hovering the wordmark reveals the window controls on macOS.
    fn wordmark(_: App) Rect {
        return .{ .x = 24, .y = 12, .w = 92, .h = 36 };
    }

    /// The top strip moves the window, except where the theme switch sits.
    fn draggable(context: *anyopaque, x: i32, y: i32) bool {
        const a: *App = @ptrCast(@alignCast(context));
        return y < 52 and !a.themeRect().contains(x, y);
    }

    fn themeRect(a: *const App) Rect {
        return .{ .x = a.width - 172, .y = 16, .w = 148, .h = 32 };
    }
    fn disclosurePage(a: *const App) bool {
        return kinds[a.page] == .accordion or kinds[a.page] == .collapsible;
    }
    fn sections(a: *const App) []const ui.Collapsible {
        return if (kinds[a.page] == .accordion) &a.export_sections else &a.clip_details;
    }
    fn layout(a: *const App, i: usize) Rect {
        var y: i32 = 208;
        for (a.sections()[0..i]) |section| y += section.height() + 4;
        return .{ .x = 256, .y = y, .w = @min(576, a.width - 296), .h = 44 };
    }
    fn bodyButton(a: *const App, i: usize) Rect {
        const h = a.layout(i);
        const visible = a.sections()[i].visibleHeight();
        return .{ .x = h.x + 14, .y = h.y + 44 + @divTrunc(visible, 8), .w = 152, .h = @min(36, @divTrunc(visible * 7, 8)) };
    }
    fn detailIndex(a: *const App, i: usize) usize {
        return if (kinds[a.page] == .accordion) i else 2;
    }
    fn hitDisclosure(a: *const App, x: i32, y: i32) ?usize {
        for (a.sections(), 0..) |section, i| {
            if (a.layout(i).contains(x, y)) return i;
            if (section.expanded and a.bodyButton(i).contains(x, y)) return 2 + i;
        }
        return null;
    }
    fn disclosureActivate(a: *App, i: usize, body: bool) void {
        if (i >= a.sections().len) return;
        a.focus = .specimen;
        a.header_index = i;
        a.in_body = body;
        if (body) {
            a.details[a.detailIndex(i)].activate();
            return;
        }
        if (kinds[a.page] == .accordion) {
            var group = ui.Accordion{ .sections = &a.export_sections };
            group.activate(i);
        } else a.clip_details[0].toggle();
    }
    fn disclosureHeight(a: *const App) i32 {
        var h: i32 = 0;
        for (a.sections()) |section| h += section.height() + 4;
        return h;
    }

    fn capacity(a: *const App) usize {
        return @min(kinds.len, @as(usize, @intCast(@max(1, @divFloor(a.height - 120, 40)))));
    }
    fn revealPage(a: *App) void {
        a.first_row = @min(a.first_row, kinds.len - a.capacity());
        if (a.page < a.first_row) a.first_row = a.page;
        if (a.page >= a.first_row + a.capacity()) a.first_row = a.page + 1 - a.capacity();
    }
    fn row(a: *const App, i: usize) Rect {
        if (i < a.first_row or i >= a.first_row + a.capacity()) return .{ .x = 0, .y = 0, .w = 0, .h = 0 };
        return .{ .x = 16, .y = 120 + @as(i32, @intCast(i - a.first_row)) * 40, .w = 184, .h = 36 };
    }

    fn containerPage(a: *const App) bool {
        return switch (kinds[a.page]) {
            .card, .frame, .empty, .group, .skeleton => true,
            else => false,
        };
    }
    fn specimen(a: *const App) Rect {
        if (kinds[a.page] == .dock) return .{ .x = 256, .y = 200, .w = @min(576, a.width - 296), .h = 260 };
        if (kinds[a.page] == .sidebar or kinds[a.page] == .scroll_area or kinds[a.page] == .table) return .{ .x = 256, .y = 200, .w = @min(if (kinds[a.page] == .table) @as(i32, 480) else 240, a.width - 280), .h = 128 };
        if (kinds[a.page] == .calendar) {
            // The grid grows and shrinks with the month's weeks, as Coss's does.
            const size = ui.Calendar.size(a.calendar.weeks());
            return .{ .x = 260, .y = 204, .w = size[0], .h = size[1] };
        }
        if (kinds[a.page] == .list_box) return .{ .x = 256, .y = 200, .w = @min(400, a.width - 296), .h = 216 };
        if (kinds[a.page] == .property_list) return .{ .x = 264, .y = 208, .w = @min(380, a.width - 312), .h = (ui.PropertyList{ .entries = &clip_properties }).height() };
        if (a.containerPage()) return .{ .x = 256, .y = 200, .w = @min(576, a.width - 296), .h = 100 };
        if (kinds[a.page] == .alert) return .{ .x = 256, .y = 200, .w = @min(576, a.width - 296), .h = 76 };
        if (kinds[a.page] == .form) return .{ .x = 260, .y = 206, .w = @min(564, a.width - 308), .h = a.preset.height() };
        if (kinds[a.page] == .fieldset) return .{ .x = 260, .y = 206, .w = @min(564, a.width - 308), .h = a.credits.height() };
        if (kinds[a.page] == .otp_field) return .{ .x = 260, .y = 233, .w = @min(290, a.width - 308), .h = 42 };
        if (a.textPage()) return .{ .x = 260, .y = 233, .w = @min(564, a.width - 308), .h = if (kinds[a.page] == .textarea) 136 else 42 };
        if (kinds[a.page] == .tabs) return .{ .x = 256, .y = 202, .w = @min(576, a.width - 296), .h = 44 };
        if (a.disclosurePage()) {
            var r = a.layout(0);
            r.h = a.disclosureHeight();
            return r;
        }
        if (a.rangePage()) return .{ .x = 260, .y = 246, .w = @min(564, a.width - 308), .h = if (kinds[a.page] == .slider) 36 else 10 };
        if (a.choicePage()) return .{ .x = 252, .y = 232, .w = @min(576, a.width - 288), .h = 132 };
        const w: i32 = switch (kinds[a.page]) {
            .toast, .tooltip, .popover, .preview_card => 128,
            .date_picker => 240,
            .menu, .context_menu => 144,
            .list_box, .property_list, .sidebar, .dock, .scroll_area, .table, .calendar => unreachable,
            .kbd => 82,
            .avatar => 36,
            .spinner => 28,
            .separator => 140,
            .card, .frame, .empty, .group, .skeleton, .alert => unreachable,
            .toolbar, .breadcrumb, .pagination => @min(300, a.width - 425),
            .select => 172,
            .autocomplete, .combobox => 224,
            .segmented_control => 240,
            .switch_control => 46,
            .checkbox => 24,
            .progress => 128,
            .badge => 76,
            .button, .toggle, .dialog, .alert_dialog, .sheet, .drawer, .command => 118,
            .toggle_group => 212,
            .color_wheel => 132,
            .curve_editor => 160,
            .form, .fieldset, .field, .input_group, .otp_field, .number_field, .textarea, .input, .label, .icon, .tabs, .accordion, .collapsible, .radio_group, .checkbox_group, .slider, .meter => unreachable,
        };
        const h: i32 = switch (kinds[a.page]) {
            .toast, .tooltip, .popover, .preview_card => 38,
            .menu, .context_menu, .date_picker => 38,
            .list_box, .property_list, .sidebar, .dock, .scroll_area, .table, .calendar => unreachable,
            .kbd => 30,
            .avatar => 36,
            .spinner => 28,
            .separator => 1,
            .card, .frame, .empty, .group, .skeleton, .alert => unreachable,
            .toolbar, .breadcrumb, .pagination => 36,
            .select => 40,
            .autocomplete, .combobox => 42,
            .switch_control, .checkbox => 24,
            .progress => 8,
            .badge => 28,
            .segmented_control, .button, .toggle, .toggle_group, .dialog, .alert_dialog, .sheet, .drawer, .command => 38,
            .color_wheel => 132,
            .curve_editor => 160,
            .form, .fieldset, .field, .input_group, .otp_field, .number_field, .textarea, .input, .label, .icon, .tabs, .accordion, .collapsible, .radio_group, .checkbox_group, .slider, .meter => unreachable,
        };
        // The wheel's card is taller, so it's centered lower.
        const middle: i32 = if (kinds[a.page] == .color_wheel) 272 else if (kinds[a.page] == .curve_editor) 286 else 224;
        return .{ .x = @min(a.width - 48, 824) - w, .y = middle - @divTrunc(h, 2), .w = w, .h = h };
    }
    fn choicePage(a: *const App) bool {
        return kinds[a.page] == .radio_group or kinds[a.page] == .checkbox_group;
    }
    fn rangePage(a: *const App) bool {
        return kinds[a.page] == .slider or kinds[a.page] == .meter;
    }
    fn textPage(a: *const App) bool {
        return kinds[a.page] == .input or kinds[a.page] == .label or kinds[a.page] == .icon or kinds[a.page] == .textarea or kinds[a.page] == .number_field or kinds[a.page] == .input_group or kinds[a.page] == .field or kinds[a.page] == .otp_field;
    }
    fn fieldLabel(a: *const App) ui.Label {
        if (kinds[a.page] == .otp_field) return .{ .text = "Verification code" };
        if (kinds[a.page] == .field) return a.export_name.label;
        if (kinds[a.page] == .input_group) return a.filter.label;
        if (kinds[a.page] == .icon) return .{ .text = "Search icons" };
        return .{ .text = if (kinds[a.page] == .number_field) a.frames.label else if (kinds[a.page] == .input) "Sequence name" else if (kinds[a.page] == .textarea) "Edit notes" else "Clip name" };
    }
    fn labelRect(a: *const App) Rect {
        const r = a.specimen();
        return .{ .x = r.x, .y = r.y - 29, .w = r.w, .h = 24 };
    }
    fn halo(c: Canvas, r: Rect, radius: i32, t: ui.Theme, base: u24) void {
        c.rounded(.{ .x = r.x - 5, .y = r.y - 5, .w = r.w + 10, .h = r.h + 10 }, radius + 5, ui.blend(base, t.ring, 0.24));
        c.rounded(.{ .x = r.x - 3, .y = r.y - 3, .w = r.w + 6, .h = r.h + 6 }, radius + 3, t.ring);
        c.rounded(.{ .x = r.x - 1, .y = r.y - 1, .w = r.w + 2, .h = r.h + 2 }, radius + 1, base);
    }

    fn draw(a: *App, c: Canvas) void {
        const theme = if (a.appearance.selected == 0) ui.Theme.dark else ui.Theme.light;
        c.color(theme.background);
        _ = s.SDL_RenderClear(c.renderer);
        c.fill(.{ .x = 0, .y = 0, .w = 212, .h = a.height }, theme.panel);
        c.typeAt(24 + a.window_controls.shift(24, 16), 19, "ChezUI", theme.ink, 23, false);
        if (a.focus == .appearance and a.keyboard_focus) halo(c, a.themeRect(), 16, theme, theme.background);
        a.appearance.draw(c, a.themeRect(), theme);
        c.text(24, 87, "Components", theme.muted);
        for (kinds, 0..) |kind, i| {
            const r = a.row(i);
            if (r.h == 0) continue;
            if (a.focus == .catalog and i == a.page and a.keyboard_focus) c.pill(.{ .x = r.x - 6, .y = r.y + 8, .w = 3, .h = r.h - 16 }, theme.ring);
            if (i == a.page) c.rounded(r, 8, theme.raised) else if (r.contains(a.pointer_x, a.pointer_y)) c.rounded(r, 8, ui.blend(theme.panel, theme.raised, 0.5));
            c.text(r.x + 12, r.y + 8, kind.title(), theme.ink);
        }
        c.text(240, 22, "Component explorer", theme.muted);
        c.typeAt(240, 85, kinds[a.page].title(), theme.ink, 32, false);
        c.text(240, 154, "Preview", theme.muted);
        const surface = Rect{ .x = 240, .y = 184, .w = @min(608, a.width - 264), .h = if (kinds[a.page] == .list_box) 248 else if (kinds[a.page] == .property_list) a.specimen().h + 48 else if (kinds[a.page] == .dock) a.specimen().h + 32 else if (kinds[a.page] == .sidebar or kinds[a.page] == .scroll_area or kinds[a.page] == .table) 160 else if (kinds[a.page] == .calendar) a.specimen().h + 40 else if (a.containerPage()) 132 else if (kinds[a.page] == .alert) 108 else if (kinds[a.page] == .form) a.preset.height() + 44 else if (kinds[a.page] == .fieldset) a.credits.height() + 44 else if (kinds[a.page] == .field) 148 else if (a.textPage()) a.specimen().h + 70 else if (kinds[a.page] == .tabs) 170 else if (a.disclosurePage()) a.disclosureHeight() + 44 else if (a.choicePage()) 192 else if (a.rangePage()) 128 else if (kinds[a.page] == .color_wheel) 176 else if (kinds[a.page] == .curve_editor) 204 else 80 };
        if (theme.relief) c.shadow(surface, 12, 4, 3, theme);
        c.rounded(surface, 12, theme.panel);
        if (kinds[a.page] != .list_box and kinds[a.page] != .dock and kinds[a.page] != .property_list and kinds[a.page] != .table and kinds[a.page] != .scroll_area and kinds[a.page] != .sidebar and kinds[a.page] != .calendar and !a.containerPage() and kinds[a.page] != .alert and !a.textPage() and !a.disclosurePage() and kinds[a.page] != .tabs and kinds[a.page] != .fieldset and kinds[a.page] != .form) c.text(260, 214, switch (kinds[a.page]) {
            .form, .fieldset, .field, .input_group, .otp_field, .number_field, .textarea, .input, .label, .icon, .tabs, .accordion, .collapsible => unreachable,
            .switch_control => "Show guides",
            .select => a.preview_scale.name,
            .autocomplete, .combobox => a.suggestions().picker.name,
            .checkbox => "Snap to grid",
            .progress => "Exporting",
            .badge => "Review status",
            .segmented_control => "View",
            .button => if (a.markers == 0) "Markers" else "Marker added",
            .command => a.applied_action,
            .drawer => "Audio tracks",
            .sheet => "Viewer inspector",
            .toolbar => if (a.markers == 0) "No markers" else "Timeline markers",
            .breadcrumb => "Location",
            .pagination => page_labels[a.paging.current],
            .toast => "Timeline",
            .tooltip => "Viewer scale",
            .popover => "Source media",
            .preview_card => "Linked clip",
            .menu, .context_menu => a.applied_action,
            .date_picker => "Review date",
            .list_box, .property_list, .sidebar, .dock, .scroll_area, .table, .calendar => unreachable,
            .kbd => "Open command palette",
            .avatar => "Maya Chen",
            .spinner => "Rendering proxy",
            .separator => "Audio tracks",
            .card, .frame, .empty, .group, .skeleton, .alert => unreachable,
            .dialog => "Viewer preferences",
            .alert_dialog => a.markerStatus(),
            .toggle => "Text style",
            .toggle_group => "Alignment",
            .radio_group => a.quality.name,
            .checkbox_group => a.overlays.name,
            .slider => a.opacity.label,
            .color_wheel => a.shadows.label,
            .curve_editor => a.curve_editor.label,
            .meter => a.storage.label,
        }, theme.ink);
        var interactive_theme = theme;
        interactive_theme.raised = ui.blend(theme.raised, theme.ink, 0.12 * a.hover[0]);
        interactive_theme.accent = ui.blend(theme.accent, theme.on_accent, 0.09 * a.hover[0]);
        if (a.focus == .specimen and a.keyboard_focus) switch (kinds[a.page]) {
            .switch_control, .segmented_control => halo(c, a.specimen(), @divFloor(a.specimen().h, 2), theme, theme.panel),
            .checkbox => halo(c, a.specimen(), 5, theme, theme.panel),
            else => {},
        };
        switch (kinds[a.page]) {
            .segmented_control => a.views.draw(c, a.specimen(), interactive_theme),
            .switch_control => a.toggle.draw(c, a.specimen(), interactive_theme),
            .checkbox => a.checkbox.draw(c, a.specimen(), interactive_theme),
            .progress => {
                // A bar, and the same progress as a ring for tight spots.
                var bar = a.specimen();
                bar.w -= 44;
                (ui.Progress{ .fraction = a.export_bar.value }).draw(c, bar, theme);
                (ui.ProgressRing{ .label = "Exporting", .fraction = a.export_bar.value }).draw(c, .{ .x = bar.x + bar.w + 16, .y = bar.y + @divTrunc(bar.h, 2) - 14, .w = 28, .h = 28 }, theme);
            },
            .badge => (ui.Badge{ .label = "In review" }).draw(c, a.specimen(), theme),
            .button => a.button.draw(c, a.specimen(), interactive_theme, a.focus == .specimen),
            .spinner => (ui.Spinner{}).draw(c, a.specimen(), theme, a.loading_tick, a.reduced_motion),
            .skeleton => {
                const r = a.specimen();
                for ([_]i32{ 3, 2, 1 }, 0..) |fraction, i| (ui.Skeleton{}).draw(c, .{ .x = r.x + 12, .y = r.y + 12 + @as(i32, @intCast(i)) * 24, .w = @divTrunc((r.w - 24) * fraction, 4), .h = 12 }, a.viewport(), theme, a.loading_tick, a.reduced_motion);
            },
            .card => {
                const body = (ui.Card{ .title = "Interview A" }).draw(c, a.specimen(), theme);
                c.text(body.x, body.y, "Camera 02  /  24 fps", theme.muted);
                drawLevels(c, .{ .x = body.x + @divTrunc(body.w, 2), .y = body.y - 28, .w = @divTrunc(body.w, 2), .h = body.h + 28 }, theme);
            },
            .frame => {
                const body = (ui.Frame{ .caption = "Audio preview" }).draw(c, a.specimen(), theme);
                for (0..48) |i| {
                    const h: i32 = 6 + @as(i32, @intCast((i * 17 + i * i) % 32));
                    c.pill(.{ .x = body.x + 12 + @divTrunc((body.w - 24) * @as(i32, @intCast(i)), 48), .y = body.y + @divTrunc(body.h - h, 2), .w = 3, .h = h }, theme.accent);
                }
            },
            .empty => (ui.Empty{ .title = "No markers yet", .description = "Press M during playback to add a marker." }).draw(c, a.specimen(), theme),
            .group => {
                var r = a.specimen();
                r.h = 34;
                r.y += 28;
                for ([_][:0]const u8{ "Video", "Audio", "Captions" }, 0..) |label, i| (ui.Badge{ .label = label }).draw(c, (ui.Group{}).item(r, i, 3).?, theme);
            },
            .toolbar => a.tools.draw(c, a.specimen(), theme, a.focus == .specimen),
            .breadcrumb => a.trail.draw(c, a.specimen(), theme, a.focus == .specimen),
            .pagination => for (page_labels, 0..) |label, i| {
                const cell = (ui.Group{}).item(a.specimen(), i, 3).?;
                (ui.Toggle{ .label = label, .pressed = i == a.paging.current }).draw(c, cell, theme, a.focus == .specimen and a.page_focus == i);
            },
            .toast, .tooltip, .popover, .preview_card => a.floatTrigger().draw(c, a.specimen(), theme, a.focus == .specimen and a.keyboard_focus),
            .menu, .context_menu => a.menuTrigger().draw(c, a.specimen(), theme, a.focus == .specimen and a.actions_menu.anchor == null),
            .sidebar => a.sidebar.draw(c, a.specimen(), theme, a.focus == .specimen),
            .table => a.table.draw(c, a.specimen(), theme),
            .list_box => {
                const r = a.specimen();
                if (a.focus == .specimen and a.keyboard_focus) c.rounded(.{ .x = r.x - 2, .y = r.y - 2, .w = r.w + 4, .h = r.h + 4 }, 12, theme.ring);
                c.rounded(r, 10, ui.blend(theme.panel, theme.background, 0.5));
                const clipped = c.clipTo(r);
                defer clipped.unclip(c);
                const range = a.clips.visible(r);
                for (range[0]..range[1]) |i| {
                    const item = a.clips.rowRect(r, i);
                    a.clips.drawRow(clipped, item, theme, a.clips.selected == i, a.focus == .specimen and a.keyboard_focus, a.clip_hover == i);
                    const thumb = Rect{ .x = item.x + 12, .y = item.y + 8, .w = 64, .h = 36 };
                    if (a.thumbnails[i]) |texture| clipped.image(texture, thumb) else clipped.rounded(thumb, 4, theme.raised);
                    clipped.text(thumb.x + thumb.w + 12, item.y + 8, clip_names[i], theme.ink);
                    clipped.typeAt(thumb.x + thumb.w + 12, item.y + 28, clip_lengths[i], theme.muted, 12, false);
                }
                a.clips.drawScrollbar(clipped, r, theme);
            },
            .property_list => (ui.PropertyList{ .entries = &clip_properties }).draw(c, a.specimen(), theme),
            .dock => a.drawDock(c, theme),
            .scroll_area => {
                const r = a.specimen();
                if (a.focus == .specimen and a.keyboard_focus) c.rounded(.{ .x = r.x - 2, .y = r.y - 2, .w = r.w + 4, .h = r.h + 4 }, 10, theme.ring);
                a.scroll.draw(c, r, theme);
            },
            .calendar => a.calendar.draw(c, a.specimen(), theme, a.focus == .specimen and a.keyboard_focus, a.date_hover),
            .date_picker => a.date_picker.drawTrigger(c, a.specimen(), theme, a.focus == .specimen and a.keyboard_focus and !a.date_picker.opened, a.hover[0]),
            .kbd => a.shortcut.draw(c, a.specimen(), theme),
            .avatar => a.avatar.draw(c, a.specimen(), theme),
            .separator => (ui.Separator{}).draw(c, a.specimen(), theme),
            .alert => a.alert.draw(c, a.specimen(), theme),
            .command => a.command_trigger.draw(c, a.specimen(), theme, a.focus == .specimen and !a.commands.dialog.opened),
            .drawer => a.drawer_trigger.draw(c, a.specimen(), theme, a.focus == .specimen and a.keyboard_focus and !a.currentDialog().opened),
            .sheet => a.sheet_trigger.draw(c, a.specimen(), theme, a.focus == .specimen and a.keyboard_focus and !a.currentDialog().opened),
            .dialog => a.settings_trigger.draw(c, a.specimen(), theme, a.focus == .specimen and a.keyboard_focus and !a.currentDialog().opened),
            .alert_dialog => a.clear_trigger.draw(c, a.specimen(), theme, a.focus == .specimen and a.keyboard_focus and !a.currentDialog().opened),
            .toggle => a.bold.draw(c, a.specimen(), interactive_theme, a.focus == .specimen),
            .toggle_group => a.alignment.draw(c, a.specimen(), interactive_theme, a.focus == .specimen),
            .radio_group => a.quality.drawHovered(c, a.specimen(), theme, a.focus == .specimen, &a.hover),
            .checkbox_group => a.overlays.drawHovered(c, a.specimen(), theme, a.focus == .specimen, &a.hover),
            .slider => a.opacity.draw(c, a.specimen(), interactive_theme, a.focus == .specimen),
            .color_wheel => a.shadows.draw(c, a.specimen(), interactive_theme, a.focus == .specimen),
            .curve_editor => a.curve_editor.draw(c, a.specimen(), a.tone, interactive_theme.ink, interactive_theme, a.focus == .specimen),
            .meter => a.storage.draw(c, a.specimen(), theme),
            .field => a.export_name.draw(c, a.labelRect(), a.specimen(), theme, a.focus == .specimen, a.keyboard_focus),
            .select => a.preview_scale.draw(c, a.specimen(), theme, a.focus == .specimen and a.keyboard_focus, a.hover[0]),
            .autocomplete, .combobox => {
                const r = a.specimen();
                if (a.focus == .specimen and a.keyboard_focus) c.rounded(.{ .x = r.x - 2, .y = r.y - 2, .w = r.w + 4, .h = r.h + 4 }, 10, theme.ring);
                c.rounded(r, 8, theme.background);
                var edit = r;
                edit.w -= 30;
                a.suggestions().editor.drawContent(c, edit, theme, a.focus == .specimen and !a.browsing_suggestions);
                ui.Select.drawChevron(c, r, theme, a.suggestions().picker.opened);
            },
            .fieldset => a.credits.draw(c, a.specimen(), theme, a.focus == .specimen, a.keyboard_focus),
            .form => {
                a.preset.draw(c, a.specimen(), theme, a.focus == .specimen, a.keyboard_focus);
                if (a.saved_preset != null) {
                    const b = a.preset.buttonRect(a.specimen());
                    c.text(b.x + b.w + 16, b.y + 10, "Preset created", theme.ink);
                }
            },
            .input_group, .otp_field, .number_field, .textarea, .input, .label, .icon => {
                a.fieldLabel().draw(c, a.labelRect(), theme);
                if (kinds[a.page] != .otp_field and a.focus == .specimen and a.keyboard_focus) {
                    const r = a.specimen();
                    c.rounded(.{ .x = r.x - 2, .y = r.y - 2, .w = r.w + 4, .h = r.h + 4 }, 10, theme.ring);
                }
                if (kinds[a.page] == .otp_field) a.otp.draw(c, a.specimen(), theme, a.focus == .specimen) else if (kinds[a.page] == .input_group) a.filter.draw(c, a.specimen(), theme, a.focus == .specimen, a.keyboard_focus, a.hover[0]) else if (kinds[a.page] == .number_field) a.frames.drawHovered(c, a.specimen(), theme, a.focus == .specimen, &a.hover) else if (kinds[a.page] == .textarea) a.notes.draw(c, a.specimen(), theme, a.focus == .specimen) else if (kinds[a.page] == .icon) a.icon_query.draw(c, a.specimen(), theme, a.focus == .specimen) else a.field.draw(c, a.specimen(), theme, a.focus == .specimen);
                if (kinds[a.page] == .icon) a.drawIcons(c, theme);
            },
            .tabs => {
                a.tabs.draw(c, a.specimen(), theme, a.focus == .specimen and !a.panel_focus, &a.hover);
                if (a.focus == .specimen and a.panel_focus) {
                    const r = a.specimen();
                    c.rounded(.{ .x = r.x, .y = 258, .w = r.w, .h = 80 }, 8, theme.accent);
                    c.rounded(.{ .x = r.x + 2, .y = 260, .w = r.w - 4, .h = 76 }, 6, theme.panel);
                }
                c.text(270, 266, panel_titles[a.tabs.selected], theme.muted);
                c.typeAt(270, 289, panel_values[a.tabs.selected], theme.ink, 24, false);
            },
            .accordion, .collapsible => for (a.sections(), 0..) |section, i| {
                const focused = a.focus == .specimen and a.header_index == i;
                section.draw(c, a.layout(i), theme, focused and !a.in_body, a.hover[i]);
                const body = a.bodyButton(i);
                if (body.h >= 18) {
                    var faded = c;
                    faded.opacity = section.reveal.value;
                    a.details[a.detailIndex(i)].draw(faded, body, theme, focused and a.in_body);
                }
            },
        }
        if (a.rangePage()) {
            var buffer: [32]u8 = undefined;
            const value = if (kinds[a.page] == .slider) if (a.opacity.primed) @as(f64, a.opacity.shown.value) * 100 else a.opacity.range.value else a.storage.range.value;
            const label = std.fmt.bufPrintSentinel(&buffer, "{d:.0}%", .{value}, 0) catch unreachable;
            c.text(surface.x + surface.w - 58, 214, label, theme.ink);
            c.text(260, 283, "0%", theme.muted);
            c.text(surface.x + surface.w - 58, 283, "100%", theme.muted);
        }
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
            // A subdued quiet button, at rest and under the pointer.
            if (kinds[a.page] == .button and a.height >= 628) {
                const y = 336 + 4 * 48;
                c.text(260, y + 9, "Subdued", theme.ink);
                const quiet = ui.Button{ .label = "Video track", .icon = ui.Icon.lucide.plus, .subdued = true };
                const x = a.specimen().x;
                for (0..2) |i| quiet.drawQuiet(c, .{ .x = x + @as(i32, @intCast(i)) * 132, .y = y + 4, .w = 120, .h = 28 }, theme, @floatFromInt(i));
            }
        }
        if (kinds[a.page] == .button and a.height >= 810) {
            c.text(240, 538, "Variants", theme.muted);
            const variants = [_]ui.Button{
                .{ .label = "Cancel", .secondary = true },
                .{ .label = "Commands", .secondary = true, .shortcut = a.shortcut },
                .{ .label = "Add track", .secondary = true, .icon = ui.Icon.lucide.plus },
                .{ .label = "Play backwards", .secondary = true, .icon = ui.Icon.lucide.play.mirrored(), .label_hidden = true },
            };
            for ([_][:0]const u8{ "Secondary", "Shortcut", "Icon", "Icon only" }, variants, 0..) |label, variant, i| {
                const right = @min(a.width - 48, 824);
                const w: i32 = if (variant.label_hidden) 40 else 180;
                const r = Rect{ .x = right - w, .y = 576 + @as(i32, @intCast(i)) * 48, .w = w, .h = 38 };
                c.text(260, r.y + 9, label, theme.ink);
                variant.draw(c, r, theme, false);
            }
        }
        if (kinds[a.page] == .checkbox and a.height >= 455) {
            c.text(240, 296, "Appearance", theme.muted);
            for ([_][:0]const u8{ "Solid", "Ghost", "Raised" }, 0..) |label, i| {
                var example = a.checkbox;
                example.appearance = @fromBackingInt(@intCast(i));
                const x = 256 + @as(i32, @intCast(i)) * 105;
                example.draw(c, .{ .x = x, .y = 338, .w = 24, .h = 24 }, theme);
                c.text(x, 374, label, theme.ink);
            }
        }
        c.text(240, a.height - 38, if (kinds[a.page] == .number_field) "↑ ↓   Step by 2       Enter   Apply       Esc   Revert" else if (kinds[a.page] == .textarea) "Enter   New line       ↑ ↓   Move caret       Tab   Leave field" else if (kinds[a.page] == .icon) "Type   Search       Click   Copy its Zig name" else if (kinds[a.page] == .dock) "Drag a title   Move       Drag a gap   Resize       Shift+arrows   Dock to an edge" else "Tab   Focus       ↑ ↓   Browse       Space   Activate", theme.muted);
        if (kinds[a.page] == .select) {
            var popup_canvas = c;
            popup_canvas.opacity = a.preview_scale.reveal.value;
            a.preview_scale.drawPopup(popup_canvas, a.preview_scale.popup(a.specimen(), a.height - 8), theme);
        }
        if (kinds[a.page] == .date_picker and a.date_pop.reveal.value > 0) {
            const pc = a.date_pop.draw(c, a.specimen(), a.datePopover(), theme);
            a.date_picker.calendar.draw(pc, a.dateBounds(), theme, a.keyboard_focus, a.date_hover);
        }
        if (a.menuPage()) a.actions_menu.draw(c, a.viewport(), theme);
        if (a.floatingPage() and kinds[a.page] != .toast and a.floating.reveal.value > 0) {
            const r = a.floatBounds();
            switch (kinds[a.page]) {
                .popover => {
                    const pc = a.floating.draw(c, a.specimen(), r, theme);
                    pc.text(r.x + 12, r.y + 14, "Interview A", theme.ink);
                    pc.text(r.x + 12, r.y + 43, "Duration   00:04:32", theme.muted);
                },
                else => {
                    const o = a.floating.origin(a.specimen(), r);
                    const pc = c.present(ui.Presence.of(a.floating.reveal.value, 0.98, 0, 0), o[0], o[1]);
                    if (kinds[a.page] == .tooltip) a.tip.draw(pc, r, theme) else a.preview.draw(pc, r, theme);
                },
            }
        }
        if (kinds[a.page] == .toast) a.toast.draw(c, a.toastRect(), theme);
        if (a.suggestionPage()) {
            var popup_canvas = c;
            popup_canvas.opacity = a.suggestions().picker.reveal.value;
            // Free-text suggestions show a highlight only once hovered or browsed, since Enter keeps the typed text otherwise.
            var shown = a.suggestions().*;
            if (shown.free_text and !a.browsing_suggestions) shown.cursor = shown.results.len;
            shown.drawPopup(popup_canvas, shown.popup(a.specimen(), a.height - 8), theme);
        }
        if (a.modalPage() and a.currentDialog().reveal.value > 0) {
            const modal = a.currentDialog().drawSurface(c, a.viewport(), a.modalBounds(), theme);
            if (kinds[a.page] == .command) {
                a.drawCommandPalette(modal, theme);
                return;
            }
            if (kinds[a.page] == .drawer) {
                const b = a.modalBounds();
                modal.pill(.{ .x = b.x + @divTrunc(b.w - 44, 2), .y = b.y + 7, .w = 44, .h = 4 }, theme.muted);
            }
            if (kinds[a.page] == .alert_dialog) {
                const r = a.modalBounds();
                modal.text(r.x + 22, r.y + 52, a.clear_alert.description, theme.muted);
                const focus = a.keyboard_focus and a.currentDialog().opened;
                a.clear_alert.cancel_button.draw(modal, a.dialogControl(0), theme, focus and a.currentDialog().focus == 0);
                var destructive = theme;
                destructive.accent = theme.destructive;
                a.clear_alert.confirm_button.draw(modal, a.dialogControl(1), destructive, focus and a.currentDialog().focus == 1);
                return;
            }
            var tint = theme;
            tint.raised = ui.blend(theme.raised, theme.ink, a.hover[0] * 0.12);
            a.guides.draw(modal, a.dialogControl(0), tint, a.currentDialog().opened and a.keyboard_focus and a.currentDialog().focus == 0);
            tint = theme;
            tint.accent = ui.blend(theme.accent, theme.on_accent, a.hover[1] * 0.09);
            a.done.draw(modal, a.dialogControl(1), tint, a.currentDialog().opened and a.keyboard_focus and a.currentDialog().focus == 1);
        }
    }

    fn drawCommandPalette(a: *App, c: Canvas, theme: ui.Theme) void {
        const r = a.modalBounds();
        const query = &a.commands.query.control;
        const line = ui.blend(theme.panel, theme.ink, 0.1);
        const search = CommandLayout.control(r, 0);
        if (query.editor.len == 0) c.text(search.x + 15, search.y + @divTrunc(search.h, 2) - 10, "Search commands…", theme.muted);
        query.editor.drawContent(c, search, theme, true);
        c.fill(CommandLayout.divider(r, r.y + CommandLayout.search_h), line);
        for (query.results[0..query.count], 0..) |option, i| {
            const item = CommandLayout.control(r, i + 1);
            if (i == query.cursor) c.rounded(item, 7, theme.raised);
            c.text(item.x + 12, item.y + @divTrunc(item.h, 2) - 10, option.label, theme.ink);
        }
        if (query.count == 0) {
            const list = Rect{ .x = r.x, .y = r.y + CommandLayout.search_h + 1, .w = r.w, .h = CommandLayout.list_pad * 2 + CommandLayout.rows * CommandLayout.row_h };
            c.center(list, "No commands found", theme.muted);
        }
        const footer_y = r.y + r.h - CommandLayout.footer_h;
        c.fill(CommandLayout.divider(r, footer_y - 1), line);
        var x = r.x + 16;
        const hints = [_][2][:0]const u8{ .{ "↑↓", "Navigate" }, .{ "↵", "Run" }, .{ "Esc", "Close" } };
        for (hints) |hint| {
            const cap = Rect{ .x = x, .y = footer_y + 10, .w = @max(22, c.measure(hint[0]) + 10), .h = 20 };
            c.rounded(cap, 5, theme.raised);
            c.typeAt(cap.x + @divTrunc(cap.w, 2), cap.y + @divTrunc(cap.h, 2), hint[0], theme.muted, 12, true);
            c.typeAt(cap.x + cap.w + 7, cap.y + 2, hint[1], theme.muted, 13, false);
            x = cap.x + cap.w + 7 + c.measure(hint[1]) + 18;
        }
    }

    /// What a pointer press at (x, y) would act on. A click only activates when the
    /// press and the release land on the same target, as in native toolkits.
    fn pressTarget(a: *App, x: i32, y: i32) PressTarget {
        if (a.menuPage() and a.actions_menu.anchor != null) {
            for (a.actions_menu.labels, 0..) |_, i| if (a.actions_menu.row(a.viewport(), i).contains(x, y)) return .{ .zone = .menu_item, .index = i };
        }
        if (a.datePage() and (kinds[a.page] == .calendar or a.date_picker.opened)) {
            for ([_]bool{ false, true }, 0..) |next, i| if (ui.Calendar.monthButton(a.dateBounds(), next).contains(x, y)) return .{ .zone = .month_button, .index = i };
            if (a.dateGrid().hit(a.dateBounds(), x, y)) |date| return .{ .zone = .day, .index = @intCast(date.order()) };
        }
        if (a.currentDialog().opened) {
            for (0..if (kinds[a.page] == .command) a.commands.query.control.count + 1 else @as(usize, 2)) |i| if (a.dialogControl(i).contains(x, y)) return .{ .zone = .dialog_control, .index = i };
            return .{ .zone = if (a.modalBounds().contains(x, y)) .dialog else .backdrop };
        }
        if (a.suggestionPage() and a.suggestions().picker.opened) {
            const p = a.suggestions().popup(a.specimen(), a.height - 8);
            if (p.contains(x, y)) return .{ .zone = .popup, .index = a.suggestions().view().hit(p, x, y) orelse 99 };
        }
        if (kinds[a.page] == .select and a.preview_scale.opened) {
            const p = a.preview_scale.popup(a.specimen(), a.height - 8);
            if (p.contains(x, y)) return .{ .zone = .popup, .index = a.preview_scale.hit(p, x, y) orelse 99 };
        }
        if (kinds[a.page] == .popover and a.floating.opened and a.floatBounds().contains(x, y)) return .{ .zone = .popup };
        if (a.textPage() and a.labelRect().contains(x, y)) return .{ .zone = .label };
        for (0..kinds.len) |i| if (a.row(i).contains(x, y)) return .{ .zone = .catalog, .index = i };
        if (a.themeRect().contains(x, y)) return .{ .zone = .appearance, .index = a.appearance.hit(a.themeRect(), x, y) orelse 0 };
        const r = a.specimen();
        const part: ?usize = switch (kinds[a.page]) {
            .form => if (a.preset.buttonRect(r).contains(x, y)) 100 else a.preset.fieldset.hit(r, x, y),
            .fieldset => a.credits.hit(r, x, y),
            .segmented_control => a.views.hit(r, x, y),
            .toggle_group => a.alignment.hit(r, x, y),
            .tabs => a.tabs.hit(r, x, y),
            .radio_group => a.quality.hit(r, x, y),
            .checkbox_group => a.overlays.hit(r, x, y),
            .accordion, .collapsible => a.hitDisclosure(x, y),
            .toolbar => a.tools.hit(r, x, y),
            .breadcrumb => for (0..a.trail.current) |i| {
                if (a.trail.cell(r, i).contains(x, y)) break i;
            } else null,
            .pagination => for (0..3) |i| {
                if ((ui.Group{}).item(r, i, 3).?.contains(x, y)) break i;
            } else null,
            .sidebar => for (0..a.sidebar.count()) |i| {
                if (a.sidebar.row(r, i).contains(x, y)) break i;
            } else null,
            .list_box => a.clips.hit(r, x, y),
            .input_group => if (a.filter.actionRect(r).contains(x, y)) 1 else if (r.contains(x, y)) 0 else null,
            .number_field => for ([_]bool{ false, true }, 0..) |up, i| {
                if (ui.NumberField.stepRect(r, up).contains(x, y)) break i + 1;
            } else if (r.contains(x, y)) 0 else null,
            else => if (r.contains(x, y)) 0 else null,
        };
        if (part) |i| return .{ .zone = .specimen, .index = i };
        return .{ .zone = .none };
    }

    fn click(a: *App, x: i32, y: i32) void {
        if (a.menuPage() and a.actions_menu.anchor != null) {
            for (a.actions_menu.labels, 0..) |_, i| if (a.actions_menu.row(a.viewport(), i).contains(x, y)) {
                a.chooseMenu(i);
                return;
            };
            a.actions_menu.anchor = null;
            if (a.specimen().contains(x, y)) return;
        }
        if (a.datePage() and (kinds[a.page] == .calendar or a.date_picker.opened)) {
            for ([_]bool{ false, true }) |next| if (ui.Calendar.monthButton(a.dateBounds(), next).contains(x, y)) {
                a.dateGrid().cursor.shiftMonth(if (next) 1 else -1);
                a.focus = .specimen;
                return;
            };
            if (a.dateGrid().hit(a.dateBounds(), x, y)) |date| {
                a.focus = .specimen;
                a.keyboard_focus = false;
                a.dateGrid().cursor = date;
                a.dateCommit();
                return;
            }
            a.date_picker.opened = false;
        }

        if (kinds[a.page] == .popover and a.floating.opened and !a.specimen().contains(x, y) and !a.floatBounds().contains(x, y)) a.floating.opened = false;
        if (a.currentDialog().opened) {
            a.keyboard_focus = false;
            for (0..if (kinds[a.page] == .command) a.commands.query.control.count + 1 else @as(usize, 2)) |i| if (a.dialogControl(i).contains(x, y)) {
                if (a.pressed_modal == i) a.dialogAction(i);
                a.pressed_modal = null;
                return;
            };
            a.pressed_modal = null;
            if (kinds[a.page] != .alert_dialog and !a.modalBounds().contains(x, y)) a.dismissDialog();
            return;
        }
        if (a.suggestionPage() and a.suggestions().picker.opened) {
            const p = a.suggestions().popup(a.specimen(), a.height - 8);
            if (p.contains(x, y)) {
                if (a.suggestions().view().hit(p, x, y)) |i| {
                    _ = a.suggestions().commit(i);
                    a.browsing_suggestions = false;
                }
                return;
            }
            if (!a.specimen().contains(x, y)) {
                a.suggestions().cancel();
                a.browsing_suggestions = false;
            }
        }
        if (kinds[a.page] == .select and a.preview_scale.opened) {
            const popup = a.preview_scale.popup(a.specimen(), a.height - 8);
            if (popup.contains(x, y)) {
                if (a.preview_scale.hit(popup, x, y)) |i| _ = a.preview_scale.commit(i);
                a.keyboard_focus = false;
                return;
            }
            a.preview_scale.cancel();
            if (a.specimen().contains(x, y)) return;
        }
        if (kinds[a.page] == .form) {
            a.keyboard_focus = false;
            if (a.preset.buttonRect(a.specimen()).contains(x, y)) {
                a.preset.button_focus = true;
                if (a.preset.button.release()) a.submitPreset();
                return;
            }
            if (a.preset.fieldset.hit(a.specimen(), x, y)) |i| {
                a.focus = .specimen;
                a.preset.button_focus = false;
                a.preset.fieldset.current = i;
                return;
            } else if (a.specimen().contains(x, y)) return;
        }
        if (kinds[a.page] == .fieldset) {
            if (a.credits.hit(a.specimen(), x, y)) |i| {
                if (a.focus == .specimen and a.credits.current != i) _ = a.credits.fields[a.credits.current].validate();
                a.credits.current = i;
                a.focus = .specimen;
                a.keyboard_focus = false;
                return;
            } else if (a.specimen().contains(x, y)) return;
            if (a.focus == .specimen) _ = a.credits.fields[a.credits.current].validate();
        }
        if (kinds[a.page] == .field and a.focus == .specimen and (a.themeRect().contains(x, y) or for (0..kinds.len) |i| {
            if (a.row(i).contains(x, y)) break true;
        } else false)) _ = a.export_name.validate();
        if (kinds[a.page] == .number_field and a.focus == .specimen and !a.specimen().contains(x, y)) a.frames.commit();
        a.keyboard_focus = false;
        if (a.textPage() and a.labelRect().contains(x, y)) {
            if (kinds[a.page] == .input_group) a.filter.focus = .entry;
            a.focus = .specimen;
            return;
        }
        for (kinds, 0..) |_, i| {
            if (a.row(i).contains(x, y)) {
                a.page = i;
                a.focus = .catalog;
                return;
            }
        }
        if (a.themeRect().contains(x, y)) {
            a.focus = .appearance;
            a.appearance.click(a.themeRect(), x, y);
        } else if (a.interactive() and a.specimen().contains(x, y)) {
            if (a.disclosurePage()) {
                if (a.hitDisclosure(x, y)) |hit| a.disclosureActivate(hit % 2, hit >= 2);
                return;
            }
            if (kinds[a.page] == .radio_group and !a.quality.click(a.specimen(), x, y)) return;
            if (kinds[a.page] == .checkbox_group and !a.overlays.click(a.specimen(), x, y)) return;
            a.focus = .specimen;
            switch (kinds[a.page]) {
                .segmented_control => a.views.click(a.specimen(), x, y),
                .switch_control => a.toggle.activate(),
                .checkbox => a.checkbox.activate(),
                .otp_field, .form, .fieldset, .field => {},
                .color_wheel, .curve_editor => {},
                .toolbar => if (a.tools.hit(a.specimen(), x, y)) |i| a.navAction(i),
                .breadcrumb => for (0..a.trail.current) |i| {
                    if (a.trail.cell(a.specimen(), i).contains(x, y)) {
                        a.navAction(i);
                        break;
                    }
                },
                .pagination => for (0..3) |i| {
                    if ((ui.Group{}).item(a.specimen(), i, 3).?.contains(x, y)) {
                        a.navAction(i);
                        break;
                    }
                },
                .toast, .tooltip, .popover, .preview_card => a.floatActivate(),
                .calendar => {},
                .sidebar => for (0..a.sidebar.count()) |i| {
                    if (a.sidebar.row(a.specimen(), i).contains(x, y)) {
                        a.sidebar.activate(i);
                        break;
                    }
                },
                .list_box => if (a.clips.hit(a.specimen(), x, y)) |i| a.clips.select(a.specimen(), i),
                .property_list => {},
                .table, .scroll_area, .dock => {},
                .menu => a.actions_menu.open(a.specimen()),
                .context_menu => {},
                .date_picker => a.date_picker.open(),
                .select => a.preview_scale.open(),
                .dialog, .alert_dialog, .sheet, .drawer, .command => a.openDialog(),
                .autocomplete, .combobox => {
                    a.suggestions().open();
                    a.browsing_suggestions = false;
                },
                .input_group => if (a.filter.actionRect(a.specimen()).contains(x, y)) {
                    if (a.filter.action.release()) a.clearFilter();
                } else {
                    a.filter.focus = .entry;
                },
                .number_field => for ([_]bool{ false, true }) |up| {
                    if (ui.NumberField.stepRect(a.specimen(), up).contains(x, y)) a.frames.adjust(up);
                },
                .button => if (a.button.release()) {
                    a.markers += 1;
                },
                .toggle => a.bold.activate(),
                .toggle_group => a.alignment.click(a.specimen(), x, y),
                .tabs => if (a.tabs.hit(a.specimen(), x, y)) |i| {
                    _ = a.tabs.select(i);
                    a.panel_focus = false;
                },
                .card, .frame, .empty, .group, .spinner, .skeleton, .kbd, .avatar, .separator, .alert, .progress, .badge => {},
                .textarea, .input, .label, .icon, .accordion, .collapsible, .radio_group, .checkbox_group, .slider, .meter => {},
            }
        }
    }

    fn key(a: *App, code: s.SDL_Keycode, shift: bool) void {
        if (kinds[a.page] == .dock and a.focus == .specimen and a.dockKey(code, shift)) return;
        if (kinds[a.page] == .list_box and a.focus == .specimen) {
            const r = a.specimen();
            switch (code) {
                s.SDLK_UP => a.clips.key(r, .up),
                s.SDLK_DOWN => a.clips.key(r, .down),
                s.SDLK_PAGEUP => a.clips.key(r, .page_up),
                s.SDLK_PAGEDOWN => a.clips.key(r, .page_down),
                s.SDLK_HOME => a.clips.key(r, .home),
                s.SDLK_END => a.clips.key(r, .end),
                else => {},
            }
            if (code != s.SDLK_TAB) return;
        }
        if (kinds[a.page] == .scroll_area and a.focus == .specimen) {
            switch (code) {
                s.SDLK_UP, s.SDLK_DOWN => a.scroll.scroll(code == s.SDLK_DOWN, 1),
                s.SDLK_PAGEUP, s.SDLK_PAGEDOWN => a.scroll.scroll(code == s.SDLK_PAGEDOWN, a.scroll.visible),
                s.SDLK_HOME, s.SDLK_END => a.scroll.scroll(code == s.SDLK_END, a.scroll.rows.len),
                else => {},
            }
            if (code != s.SDLK_TAB) return;
        }
        if (a.menuPage() and a.focus == .specimen) {
            if (a.actions_menu.anchor != null) {
                switch (code) {
                    s.SDLK_ESCAPE, s.SDLK_TAB => a.actions_menu.anchor = null,
                    s.SDLK_UP, s.SDLK_DOWN => a.actions_menu.move(code == s.SDLK_DOWN),
                    s.SDLK_RETURN, s.SDLK_SPACE => a.chooseMenu(a.actions_menu.active),
                    else => {},
                }
                if (code != s.SDLK_TAB) return;
            } else if (code == s.SDLK_APPLICATION or (shift and code == s.SDLK_F10)) {
                a.actions_menu.open(a.specimen());
                return;
            }
        }
        if (a.focus == .specimen and a.datePage() and (kinds[a.page] == .calendar or a.date_picker.opened)) {
            const grid = a.dateGrid();
            switch (code) {
                s.SDLK_LEFT => grid.key(.left, shift),
                s.SDLK_RIGHT => grid.key(.right, shift),
                s.SDLK_UP => grid.key(.up, shift),
                s.SDLK_DOWN => grid.key(.down, shift),
                s.SDLK_PAGEUP => grid.key(.page_up, shift),
                s.SDLK_PAGEDOWN => grid.key(.page_down, shift),
                s.SDLK_HOME => grid.key(.home, shift),
                s.SDLK_END => grid.key(.end, shift),
                s.SDLK_SPACE, s.SDLK_RETURN => a.dateCommit(),
                s.SDLK_TAB, s.SDLK_ESCAPE => a.date_picker.opened = false,
                else => {},
            }
            if (code != s.SDLK_TAB) return;
        }
        if (a.floatingPage() and a.focus == .specimen) {
            if (code == s.SDLK_ESCAPE) {
                a.floating.opened = false;
                a.hint_dismissed = true;
                a.toast.dismiss();
                return;
            }
            if (code == s.SDLK_TAB) a.floating.opened = false;
        }
        if (a.currentDialog().opened) {
            a.keyboard_focus = true;
            if (kinds[a.page] == .command) {
                const q = &a.commands.query.control;
                switch (code) {
                    s.SDLK_ESCAPE => a.dismissDialog(),
                    s.SDLK_TAB, s.SDLK_UP, s.SDLK_DOWN => q.move(code == s.SDLK_DOWN or (code == s.SDLK_TAB and !shift)),
                    s.SDLK_RETURN => a.dialogAction(q.cursor + 1),
                    else => {
                        const before = q.editor.revision;
                        if (a.editKey(&q.editor, code) and before != q.editor.revision) q.filter();
                    },
                }
                return;
            }
            switch (code) {
                s.SDLK_ESCAPE => a.dismissDialog(),
                s.SDLK_TAB => a.currentDialog().traverse(shift, 2),
                s.SDLK_SPACE, s.SDLK_RETURN => a.dialogAction(a.currentDialog().focus),
                else => {},
            }
            return;
        }
        if (a.suggestionPage() and a.focus == .specimen) {
            a.keyboard_focus = true;
            switch (code) {
                s.SDLK_TAB, s.SDLK_ESCAPE => {
                    a.suggestions().cancel();
                    a.browsing_suggestions = false;
                    if (code != s.SDLK_TAB) return;
                },
                s.SDLK_RETURN => {
                    if (a.suggestions().picker.opened) {
                        if (a.suggestions().free_text and !a.browsing_suggestions) a.suggestions().cancel() else if (a.suggestions().commit(a.suggestions().cursor)) a.browsing_suggestions = false;
                    } else a.suggestions().open();
                    return;
                },
                s.SDLK_UP, s.SDLK_DOWN => {
                    if (a.suggestions().free_text and !a.browsing_suggestions) {
                        a.suggestions().open();
                        var view = a.suggestions().view();
                        view.edge(code == s.SDLK_UP);
                        a.suggestions().cursor = view.active;
                    } else a.suggestions().move(code == s.SDLK_DOWN);
                    a.browsing_suggestions = a.suggestions().cursor < a.suggestions().count;
                    return;
                },
                else => {
                    const editor = &a.suggestions().editor;
                    const before = editor.revision;
                    if (a.editKey(editor, code)) {
                        if (before != editor.revision) {
                            a.suggestions().open();
                            a.suggestions().filter();
                        }
                        a.browsing_suggestions = false;
                    }
                    return;
                },
            }
        }
        if (kinds[a.page] == .select and a.focus == .specimen) {
            a.keyboard_focus = true;
            if (a.preview_scale.opened) {
                switch (code) {
                    s.SDLK_ESCAPE, s.SDLK_TAB => a.preview_scale.cancel(),
                    s.SDLK_DOWN, s.SDLK_UP => a.preview_scale.move(code == s.SDLK_DOWN),
                    s.SDLK_HOME, s.SDLK_END => a.preview_scale.edge(code == s.SDLK_END),
                    s.SDLK_SPACE, s.SDLK_RETURN => _ = a.preview_scale.commit(a.preview_scale.active),
                    else => {},
                }
                if (code != s.SDLK_TAB) return;
            } else switch (code) {
                s.SDLK_SPACE, s.SDLK_RETURN, s.SDLK_DOWN, s.SDLK_UP => {
                    a.preview_scale.open();
                    return;
                },
                else => {},
            }
        }
        if (kinds[a.page] == .form and a.focus == .specimen) {
            a.keyboard_focus = true;
            if (code == s.SDLK_TAB) {
                a.preset.button.down = false;
                if (a.preset.traverse(shift)) return;
            } else if (code == s.SDLK_RETURN or code == s.SDLK_KP_ENTER) {
                a.submitPreset();
                return;
            } else if (a.preset.button_focus) {
                if (code == s.SDLK_SPACE) a.preset.button.begin();
                return;
            }
        }
        if (kinds[a.page] == .field and a.focus == .specimen and (code == s.SDLK_TAB or code == s.SDLK_RETURN or code == s.SDLK_KP_ENTER)) _ = a.export_name.validate();
        a.keyboard_focus = true;
        if (kinds[a.page] == .input_group and a.focus == .specimen) {
            if (code == s.SDLK_TAB) {
                a.filter.action.down = false;
                if (a.filter.traverse(shift)) return;
            } else if (a.filter.focus == .action) {
                if (code == s.SDLK_RETURN or code == s.SDLK_SPACE) a.filter.action.begin();
                return;
            }
        }
        if (kinds[a.page] == .number_field and a.focus == .specimen) {
            switch (code) {
                s.SDLK_TAB => a.frames.commit(),
                s.SDLK_RETURN, s.SDLK_KP_ENTER => {
                    a.frames.commit();
                    return;
                },
                s.SDLK_ESCAPE => {
                    a.frames.cancel();
                    return;
                },
                s.SDLK_UP, s.SDLK_DOWN => {
                    a.frames.adjust(code == s.SDLK_UP);
                    return;
                },
                s.SDLK_V => {
                    if (!a.pasteInto(ui.NumberField.insert, &a.frames)) return;
                    return;
                },
                else => {
                    _ = a.editKey(&a.frames.editor, code);
                    return;
                },
            }
        }
        if ((a.textPage() or kinds[a.page] == .fieldset or kinds[a.page] == .form) and a.focus == .specimen and code != s.SDLK_TAB) {
            if (kinds[a.page] == .otp_field) {
                if (code == s.SDLK_V and a.pasteInto(@TypeOf(a.otp).insert, &a.otp)) return;
                _ = a.editKey(&a.otp.editor, code);
                return;
            }
            if (kinds[a.page] == .textarea) {
                switch (code) {
                    s.SDLK_RETURN, s.SDLK_KP_ENTER => a.notes.insert("\n") catch {},
                    else => _ = a.editKey(&a.notes, code),
                }
                return;
            }
            const editor = if (kinds[a.page] == .form) &a.preset.fieldset.fields[a.preset.fieldset.current].editor else if (kinds[a.page] == .fieldset) &a.credits.fields[a.credits.current].editor else if (kinds[a.page] == .field) &a.export_name.editor else if (kinds[a.page] == .input_group) &a.filter.editor else if (kinds[a.page] == .icon) &a.icon_query else &a.field;
            _ = a.editKey(editor, code);
            return;
        }
        if (kinds[a.page] == .tabs and a.focus == .specimen) {
            if (code == s.SDLK_TAB and a.panel_focus == shift) {
                a.panel_focus = !shift;
                return;
            }
            if (!a.panel_focus) switch (code) {
                s.SDLK_RIGHT, s.SDLK_LEFT => {
                    a.tabs.move(code == s.SDLK_RIGHT);
                    return;
                },
                s.SDLK_HOME, s.SDLK_END => {
                    a.tabs.edge(code == s.SDLK_END);
                    return;
                },
                else => {},
            };
        }
        if (a.disclosurePage() and a.focus == .specimen) {
            const i = a.header_index;
            const sections_list = a.sections();
            switch (code) {
                s.SDLK_TAB => {
                    if (!shift and !a.in_body and sections_list[i].expanded) {
                        a.in_body = true;
                        return;
                    }
                    if (shift and a.in_body) {
                        a.in_body = false;
                        return;
                    }
                    if (!shift and i + 1 < sections_list.len) {
                        a.header_index += 1;
                        a.in_body = false;
                        return;
                    }
                    if (shift and i > 0) {
                        a.header_index -= 1;
                        a.in_body = sections_list[i - 1].expanded;
                        return;
                    }
                },
                s.SDLK_SPACE, s.SDLK_RETURN => {
                    a.disclosureActivate(i, a.in_body);
                    return;
                },
                s.SDLK_ESCAPE => {
                    if (sections_list[i].expanded) a.disclosureActivate(i, false);
                    return;
                },
                s.SDLK_UP, s.SDLK_DOWN, s.SDLK_HOME, s.SDLK_END => {
                    if (!a.in_body) {
                        const n = sections_list.len;
                        a.header_index = switch (code) {
                            s.SDLK_HOME => 0,
                            s.SDLK_END => n - 1,
                            s.SDLK_UP => (i + n - 1) % n,
                            else => (i + 1) % n,
                        };
                    }
                    return;
                },
                else => {},
            }
        }
        if (code == s.SDLK_TAB) {
            a.button.down = false;
            if (kinds[a.page] == .fieldset and a.focus == .specimen and a.credits.traverse(shift)) return;
            if (kinds[a.page] == .checkbox_group and a.focus == .specimen and a.overlays.move(!shift, false)) return;
            a.focus = @fromBackingInt(@intCast((@as(usize, @backingInt(a.focus)) + (if (shift) @as(usize, 2) else 1)) % 3));
            if (a.focus == .specimen and !a.interactive()) a.focus = if (shift) .catalog else .appearance;
            if (kinds[a.page] == .fieldset and a.focus == .specimen) a.credits.enter(shift);
            if (kinds[a.page] == .form and a.focus == .specimen) a.preset.enter(shift);
            if (kinds[a.page] == .input_group and a.focus == .specimen) a.filter.focus = if (shift and !a.filter.action.disabled) .action else .entry;
            if (kinds[a.page] == .tabs and a.focus == .specimen) a.panel_focus = shift;
            if (a.disclosurePage() and a.focus == .specimen) {
                a.header_index = if (shift) a.sections().len - 1 else 0;
                a.in_body = shift and a.sections()[a.header_index].expanded;
            }
            if (a.focus == .specimen and kinds[a.page] == .checkbox_group) {
                a.overlays.cursor = if (shift) a.overlays.options.len - 1 else 0;
                if (a.overlays.options[a.overlays.cursor].disabled) _ = a.overlays.move(!shift, true);
            }
            return;
        }
        const back = code == s.SDLK_LEFT or code == s.SDLK_UP;
        // Page Up and Page Down choose a curve point; arrows move it.
        if (a.focus == .specimen and kinds[a.page] == .curve_editor) {
            switch (code) {
                s.SDLK_PAGEUP, s.SDLK_PAGEDOWN => a.curve_editor.choose(a.tone, code == s.SDLK_PAGEDOWN),
                s.SDLK_LEFT => a.curve_editor.nudge(&a.tone, -0.01, 0),
                s.SDLK_RIGHT => a.curve_editor.nudge(&a.tone, 0.01, 0),
                s.SDLK_UP => a.curve_editor.nudge(&a.tone, 0, 0.01),
                s.SDLK_DOWN => a.curve_editor.nudge(&a.tone, 0, -0.01),
                else => return,
            }
            return;
        }
        // Arrows nudge the wheel's puck; Home puts it back in the middle.
        if (a.focus == .specimen and kinds[a.page] == .color_wheel) {
            switch (code) {
                s.SDLK_LEFT => a.shadows.nudge(-1, 0),
                s.SDLK_RIGHT => a.shadows.nudge(1, 0),
                s.SDLK_UP => a.shadows.nudge(0, 1),
                s.SDLK_DOWN => a.shadows.nudge(0, -1),
                s.SDLK_HOME => a.shadows.reset(),
                else => return,
            }
            return;
        }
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
                if (a.interactive()) {
                    a.panel_focus = false;
                    a.focus = .specimen;
                    a.header_index = 0;
                    a.in_body = false;
                }
            } else {
                a.page = (a.page + (if (back) kinds.len - 1 else @as(usize, 1))) % kinds.len;
                a.revealPage();
            },
            .appearance => a.appearance.move(!back),
            .specimen => switch (kinds[a.page]) {
                .segmented_control => a.views.move(!back),
                .switch_control => if (activate) {
                    a.toggle.activate();
                    if (code == s.SDLK_SPACE) a.toggle.press(true);
                },
                .checkbox => if (activate) a.checkbox.activate(),
                .toolbar => if (activate) a.navAction(a.tools.focus) else a.tools.move(!back),
                .breadcrumb => if (activate) a.navAction(a.trail.focus) else if (a.trail.current > 0) {
                    a.trail.focus = (a.trail.focus + (if (back) a.trail.current - 1 else @as(usize, 1))) % a.trail.current;
                },
                .pagination => if (activate) a.navAction(a.page_focus) else {
                    a.page_focus = (a.page_focus + (if (back) @as(usize, 2) else 1)) % 3;
                },
                .toast, .tooltip, .popover, .preview_card => if (activate) a.floatActivate(),
                .calendar => {},
                .sidebar => if (activate) a.sidebar.activate(a.sidebar.focus) else {
                    const count = a.sidebar.count();
                    a.sidebar.focus = (a.sidebar.focus + if (back) count - 1 else @as(usize, 1)) % count;
                },
                .table, .scroll_area, .dock => {},
                .menu, .context_menu => if (activate) a.actions_menu.open(a.specimen()),
                .date_picker => if (activate) a.date_picker.open(),
                .button => if (activate) a.button.begin(),
                .dialog, .alert_dialog, .sheet, .drawer, .command => if (activate) a.openDialog(),
                .toggle => if (activate) a.bold.activate(),
                .toggle_group => if (activate) a.alignment.activate(a.alignment.cursor) else a.alignment.move(!back),
                .radio_group => {
                    if (activate) _ = a.quality.activate(a.quality.cursor) else _ = a.quality.move(!back, true);
                },
                .checkbox_group => {
                    if (activate) _ = a.overlays.activate(a.overlays.cursor) else _ = a.overlays.move(!back, true);
                },
                .list_box, .property_list, .autocomplete, .combobox, .select, .form, .fieldset, .field, .input_group, .otp_field, .number_field, .textarea, .input, .label, .icon, .tabs, .accordion, .collapsible, .card, .frame, .empty, .group, .spinner, .skeleton, .kbd, .avatar, .separator, .alert, .progress, .badge, .slider, .meter, .color_wheel, .curve_editor => {},
            },
        }
    }

    fn interactive(a: *const App) bool {
        return switch (kinds[a.page]) {
            .card, .frame, .empty, .group, .spinner, .skeleton, .kbd, .avatar, .separator, .alert, .progress, .badge, .meter => false,
            .slider => !a.opacity.disabled,
            .color_wheel, .curve_editor => true,
            .dock => true,
            .table, .property_list => false,
            .breadcrumb => a.trail.current > 0,
            .button => !a.button.disabled,
            .toggle => !a.bold.disabled,
            .toggle_group => a.alignment.focusable(),
            .checkbox_group => a.overlays.focusable(),
            .radio_group => a.quality.focusable(),
            else => true,
        };
    }

    /// Standard text editing for any editor: selection, word movement, and the clipboard.
    /// Returns true when the key was an editing command.
    fn editKey(a: *App, editor: anytype, code: s.SDL_Keycode) bool {
        const shift = a.mods & s.SDL_KMOD_SHIFT != 0;
        const ctrl = a.mods & s.SDL_KMOD_CTRL != 0;
        switch (code) {
            s.SDLK_LEFT, s.SDLK_RIGHT => editor.step(code == s.SDLK_RIGHT, shift, ctrl),
            s.SDLK_HOME, s.SDLK_END => editor.edge(code == s.SDLK_END, shift, ctrl),
            s.SDLK_BACKSPACE, s.SDLK_DELETE => if (ctrl) editor.eraseWord(code == s.SDLK_BACKSPACE) else editor.erase(code == s.SDLK_BACKSPACE),
            s.SDLK_A => if (ctrl) editor.selectAll() else return false,
            s.SDLK_Z => if (ctrl) {
                _ = if (shift) editor.redo() else editor.undo();
            } else return false,
            s.SDLK_Y => if (ctrl) {
                _ = editor.redo();
            } else return false,
            s.SDLK_C, s.SDLK_X => {
                if (!ctrl) return false;
                copyText(editor.selectedText());
                if (code == s.SDLK_X) _ = editor.deleteSelection();
            },
            s.SDLK_V => {
                if (!ctrl) return false;
                var buffer: [1024]u8 = undefined;
                editor.insert(clipboardText(&buffer, @hasDecl(@TypeOf(editor.*), "vertical"))) catch {};
            },
            else => return false,
        }
        return true;
    }

    /// Ctrl+V for fields that validate their own input, such as numbers and codes.
    fn pasteInto(a: *App, comptime insert: anytype, target: anytype) bool {
        if (a.mods & s.SDL_KMOD_CTRL == 0) return false;
        var buffer: [1024]u8 = undefined;
        _ = insert(target, clipboardText(&buffer, false));
        return true;
    }

    /// Places the caret for a press in the current page's text field. Returns false when
    /// (x, y) is outside every field. `clicks` of 2 and 3 select a word and a line.
    /// The bounds a text drag stays within: the command search field, or the specimen.
    fn textBounds(a: *App) Rect {
        return if (kinds[a.page] == .command and a.commands.dialog.opened) a.dialogControl(0) else a.specimen();
    }

    fn placeText(a: *App, c: Canvas, x: i32, y: i32, extend: bool, clicks: u8) bool {
        const Hit = struct {
            fn apply(editor: anytype, n: u8) void {
                if (n == 2) editor.selectWord() else if (n >= 3) editor.selectLine();
            }
        };
        switch (kinds[a.page]) {
            .form => if (a.preset.fieldset.hit(a.specimen(), x, y)) |i| {
                const r = a.preset.fieldset.editRect(a.specimen(), i);
                if (!r.contains(x, y)) return false;
                a.preset.fieldset.current = i;
                a.preset.fieldset.fields[i].editor.place(c, r, x, extend);
                Hit.apply(&a.preset.fieldset.fields[i].editor, clicks);
                return true;
            },
            .fieldset => if (a.credits.hit(a.specimen(), x, y)) |i| {
                const r = a.credits.editRect(a.specimen(), i);
                if (!r.contains(x, y)) return false;
                if (a.focus == .specimen and a.credits.current != i) _ = a.credits.fields[a.credits.current].validate();
                a.credits.current = i;
                a.credits.fields[i].editor.place(c, r, x, extend);
                Hit.apply(&a.credits.fields[i].editor, clicks);
                return true;
            },
            .input_group => {
                const r = a.filter.editRect(a.specimen());
                if (!r.contains(x, y)) return false;
                a.filter.editor.place(c, r, x, extend);
                Hit.apply(&a.filter.editor, clicks);
                return true;
            },
            .number_field => {
                const r = ui.NumberField.editRect(a.specimen());
                if (!r.contains(x, y)) return false;
                a.frames.editor.place(c, r, x, extend);
                Hit.apply(&a.frames.editor, clicks);
                return true;
            },
            .otp_field => {
                if (!a.specimen().contains(x, y)) return false;
                a.otp.place(a.specimen(), x);
                return true;
            },
            .textarea => {
                if (!a.specimen().contains(x, y)) return false;
                a.notes.placeMultiline(c, a.specimen(), x, y, extend);
                Hit.apply(&a.notes, clicks);
                return true;
            },
            .command => {
                if (!a.commands.dialog.opened) return false;
                const r = a.textBounds();
                if (!r.contains(x, y)) return false;
                const editor = &a.commands.query.control.editor;
                editor.place(c, r, x, extend);
                Hit.apply(editor, clicks);
                return true;
            },
            .field, .input, .label => {
                if (!a.specimen().contains(x, y)) return false;
                const editor = if (kinds[a.page] == .field) &a.export_name.editor else &a.field;
                editor.place(c, a.specimen(), x, extend);
                Hit.apply(editor, clicks);
                return true;
            },
            else => return false,
        }
        return false;
    }

    fn keyUp(a: *App, code: s.SDL_Keycode) void {
        if (code == s.SDLK_SPACE) a.toggle.press(false);
        if (code == s.SDLK_SPACE and kinds[a.page] == .form and a.focus == .specimen and a.preset.button.release()) a.submitPreset();
        if ((code == s.SDLK_RETURN or code == s.SDLK_SPACE) and kinds[a.page] == .input_group and a.focus == .specimen and a.filter.focus == .action and a.filter.action.release()) a.clearFilter();
        if ((code == s.SDLK_RETURN or code == s.SDLK_SPACE) and a.focus == .specimen and kinds[a.page] == .button and a.button.release()) a.markers += 1;
    }
};

const ExplorerAccess = struct {
    tree: access.Tree,
    pages: [kinds.len]*access.Node,
    page: ?usize = null,
    specimen: ?*access.Node = null,
    children: [31]*access.Node = undefined,
    form_fields: [2][3]*access.Node = undefined,
    form_button: *access.Node = undefined,
    menu_node: ?*access.Node = null,
    month_buttons: ?[2]*access.Node = null,
    menu_items: [4]*access.Node = undefined,
    floating_node: ?*access.Node = null,
    form_result: ?*access.Node = null,
    nav_count: usize = 0,
    entry_name: [64]u8 = undefined,
    icon_results: [32]u8 = undefined,
    modal: ?*access.Node = null,
    command_count: usize = 0,
    command_nodes: [3]*access.Node = undefined,
    modal_controls: [2]*access.Node = undefined,
    select_list: ?*access.Node = null,
    suggestions_revision: usize = 0,
    panels: [2]?*access.Node = .{ null, null },
    tab_panel: ?*access.Node = null,
    tab_index: usize = 0,
    labelled: bool = false,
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
        const covered = app.currentDialog().opened;
        const focused = !covered and window_focused and app.focus == .specimen;
        for (kinds, 0..) |kind, i| {
            var n = control(kind.title(), window_focused and !covered and app.focus == .catalog and i == app.page, i == app.page);
            n.disabled = covered;
            access.update(a.pages[i], n);
        }
        for (app.appearance.labels, 0..) |label, i| {
            var n = control(label, window_focused and !covered and app.focus == .appearance and i == app.appearance.selected, i == app.appearance.selected);
            n.disabled = covered;
            access.update(a.theme[i], n);
        }
        const info: ui.AccessibleNode = switch (kinds[app.page]) {
            .select => app.preview_scale.node(focused),
            .autocomplete, .combobox => .{ .name = app.suggestions().picker.name, .role = .combobox, .expanded = app.suggestions().picker.opened, .focused = focused and !app.browsing_suggestions, .disabled = false },
            .toast, .tooltip, .popover, .preview_card => app.floatTrigger().node(focused),
            .button => app.button.node(focused),
            .alert_dialog, .dialog, .sheet, .drawer, .command => blk: {
                var n = if (kinds[app.page] == .alert_dialog) app.clear_trigger.node(focused) else if (kinds[app.page] == .command) app.command_trigger.node(focused) else if (kinds[app.page] == .drawer) app.drawer_trigger.node(focused) else if (kinds[app.page] == .sheet) app.sheet_trigger.node(focused) else app.settings_trigger.node(focused);
                n.disabled = covered;
                break :blk n;
            },
            .card, .frame, .empty, .group, .spinner, .skeleton => .{ .name = switch (kinds[app.page]) {
                .card => "Interview A",
                .frame => "Audio preview",
                .empty => "No markers yet",
                .group => "Track types",
                .spinner => "Rendering proxy",
                .skeleton => "Loading clip details",
                else => unreachable,
            }, .role = if (kinds[app.page] == .spinner or kinds[app.page] == .skeleton) .notification else .group, .focused = false, .disabled = false },
            .toolbar, .breadcrumb, .pagination => .{ .name = switch (kinds[app.page]) {
                .toolbar => app.tools.name,
                .breadcrumb => "Project path",
                .pagination => "Pages",
                else => unreachable,
            }, .role = if (kinds[app.page] == .toolbar) .toolbar else .group, .disabled = false, .focused = false },
            .calendar => .{ .role = .group, .name = "Review calendar", .disabled = false, .focused = false },
            .date_picker => (ui.Button{ .label = app.date_picker.label(&app.date_name) }).node(focused and !app.date_picker.opened),
            .menu, .context_menu => app.menuTrigger().node(focused and app.actions_menu.anchor == null),
            .table => .{ .name = "Clip inventory", .role = .table, .disabled = false, .focused = false },
            .list_box => app.clips.node(),
            .property_list => .{ .name = "Clip properties", .role = .group, .disabled = false, .focused = false },
            .dock => .{ .name = "Editor panels", .role = .group, .disabled = false, .focused = false },
            .scroll_area => .{ .name = "Scenes", .role = .scroll_area, .disabled = false, .focused = focused },
            .sidebar => .{ .name = "Track navigation", .role = .group, .disabled = false, .focused = false },
            .kbd => app.shortcut.node(),
            .avatar => app.avatar.node(),
            .separator => .{ .name = "Audio track divider", .role = .separator, .disabled = false, .focused = false },
            .alert => app.alert.node(),
            .fieldset => app.credits.node(),
            .form => app.preset.node(),
            .toggle => app.bold.node(focused),
            .toggle_group => app.alignment.node(),
            .radio_group => app.quality.node(),
            .checkbox_group => app.overlays.node(),
            .slider => app.opacity.node(focused),
            .color_wheel => app.shadows.node(focused),
            .curve_editor => app.curve_editor.node(app.tone, focused),
            .tabs => .{ .name = app.tabs.name, .role = .tab_list, .disabled = false, .focused = false },
            .meter => app.storage.node(),
            .segmented_control => .{ .name = "View", .role = .group, .disabled = false, .focused = false },
            .switch_control => control("Show guides", focused, app.toggle.checked),
            .checkbox => control("Snap to grid", focused, app.checkbox.checked),
            else => .{ .name = kinds[app.page].title(), .role = .group, .disabled = false, .focused = false },
        };
        const changed = a.page != app.page;
        if (a.tab_panel) |panel| {
            if (changed or a.tab_index != app.tabs.selected) {
                access.chez_tab_panel(a.children[a.tab_index], panel, false);
                access.remove(a.tree.window, panel);
                a.tab_panel = null;
            }
        }
        if (changed) {
            a.menu_node = null;
            a.month_buttons = null;
            a.floating_node = null;
            a.select_list = null;
            if (a.page != null and kinds[a.page.?] == .form) {
                for (a.form_fields) |nodes| {
                    access.chez_field_description(nodes[1], nodes[2], "", false);
                    access.chez_label_for(nodes[0], nodes[1], false);
                }
                a.form_result = null;
            }
            if (a.page != null and kinds[a.page.?] == .fieldset) {
                for (0..app.credits.fields.len) |i| access.chez_label_for(a.children[i * 2], a.children[i * 2 + 1], false);
            }
            if (a.labelled) {
                if (a.page != null and kinds[a.page.?] == .field) access.chez_field_description(a.children[1], a.children[2], "", false);
                access.chez_label_for(a.children[0], a.children[1], false);
                a.labelled = false;
            }
            if (a.specimen) |old| access.remove(a.tree.window, old);
            a.panels = .{ null, null };
            a.page = app.page;
            a.specimen = access.add(a.tree.window, info, control_id);
        }
        access.update(a.specimen.?, info);
        if (app.menuPage()) {
            access.chez_description(a.specimen.?, app.applied_action.ptr);
            if (app.actions_menu.anchor != null) {
                const fresh = a.menu_node == null;
                if (fresh) a.menu_node = access.add(a.specimen.?, .{ .role = .menu, .name = "Marker actions", .disabled = false, .focused = false }, 0);
                for (0..app.actions_menu.labels.len) |i| {
                    const n = app.actions_menu.node(i, focused);
                    if (fresh) a.menu_items[i] = access.add(a.menu_node.?, n, @intCast(control_id + i + 1)) else access.update(a.menu_items[i], n);
                }
            } else if (a.menu_node) |old| {
                access.remove(a.specimen.?, old);
                a.menu_node = null;
            }
        }
        if (changed and kinds[app.page] == .table) for (0..app.table.rows.len + 1) |i| {
            const values = if (i == 0) app.table.headers else app.table.rows[i - 1];
            const row = access.add(a.specimen.?, .{ .name = if (i == 0) "Columns" else values[0], .role = .table_row, .disabled = false, .focused = false }, 0);
            for (values) |v| _ = access.add(row, .{ .name = v, .role = if (i == 0) .column_header else .table_cell, .disabled = false, .focused = false }, 0);
        };
        if (app.datePage()) {
            if (kinds[app.page] == .calendar or app.date_picker.opened) {
                if (a.month_buttons == null) {
                    var buttons: [2]*access.Node = undefined;
                    for ([_][:0]const u8{ "Previous month", "Next month" }, 0..) |label, i| buttons[i] = access.add(a.specimen.?, (ui.Button{ .label = label }).node(false), @intCast(150 + i));
                    a.month_buttons = buttons;
                }
            } else if (a.month_buttons) |buttons| {
                for (buttons) |button| access.remove(a.specimen.?, button);
                a.month_buttons = null;
            }
        }
        var date_label: [32]u8 = undefined;
        if (kinds[app.page] == .date_picker) if (app.date_picker.calendar.selected) |date| access.chez_description(a.specimen.?, date.format(&date_label).ptr);
        if (app.floatingPage()) {
            if (app.floatVisible() and a.floating_node == null) {
                const n = ui.AccessibleNode{ .name = switch (kinds[app.page]) {
                    .tooltip => app.tip.text,
                    .preview_card => app.preview.name,
                    .popover => "Interview A",
                    .toast => app.toast.message,
                    else => unreachable,
                }, .role = if (kinds[app.page] == .toast) .notification else if (kinds[app.page] == .tooltip) .tooltip else .group, .disabled = false, .focused = false };
                a.floating_node = access.add(a.specimen.?, n, 0);
                if (kinds[app.page] == .preview_card) access.chez_description(a.floating_node.?, app.preview.detail.ptr);
                if (kinds[app.page] == .popover) access.chez_description(a.floating_node.?, "Duration 00:04:32");
                if (kinds[app.page] == .tooltip) access.chez_description(a.specimen.?, app.tip.text.ptr);
            } else if (!app.floatVisible() and a.floating_node != null) {
                access.remove(a.specimen.?, a.floating_node.?);
                a.floating_node = null;
            }
        }
        if (changed and kinds[app.page] == .group) for ([_][:0]const u8{ "Video", "Audio", "Captions" }) |label| {
            _ = access.add(a.specimen.?, .{ .name = label, .role = .label, .disabled = false, .focused = false }, 0);
        };
        if (kinds[app.page] == .empty) access.chez_description(a.specimen.?, "Press M during playback to add a marker.");
        if (kinds[app.page] == .card) access.chez_description(a.specimen.?, "Camera 02  /  24 fps");
        if (kinds[app.page] == .alert) access.chez_description(a.specimen.?, app.alert.description.ptr);
        if (kinds[app.page] == .button) {
            var count: [24]u8 = undefined;
            access.chez_description(a.specimen.?, (std.fmt.bufPrintSentinel(&count, "{d} markers", .{app.markers}, 0) catch unreachable).ptr);
        }
        if (kinds[app.page] == .alert_dialog) access.chez_description(a.specimen.?, app.markerStatus().ptr);
        if (covered) {
            const fresh = a.modal == null;
            const alert = kinds[app.page] == .alert_dialog;
            if (fresh) {
                a.modal = access.add(a.tree.window, if (alert) app.clear_alert.node() else app.currentDialog().node(), 0);
                if (alert) access.chez_description(a.modal.?, app.clear_alert.description.ptr);
            }
            if (kinds[app.page] == .command) {
                const q = &app.commands.query.control;
                if (fresh) {
                    a.command_count = 0;
                    a.modal_controls[0] = access.add(a.modal.?, .{ .role = .entry, .name = "Search commands", .disabled = false, .focused = window_focused }, 0);
                }
                access.editor(a.modal_controls[0], &q.editor, false);
                while (a.command_count > q.count) {
                    a.command_count -= 1;
                    access.remove(a.modal.?, a.command_nodes[a.command_count]);
                }
                for (q.results[0..q.count], 0..) |option, i| {
                    const n = ui.AccessibleNode{ .name = option.label, .role = .option, .disabled = false, .selected = i == q.cursor, .focused = false };
                    if (i >= a.command_count) {
                        a.command_nodes[i] = access.add(a.modal.?, n, @intCast(301 + i));
                        a.command_count += 1;
                    } else access.update(a.command_nodes[i], n);
                }
            } else {
                const first = window_focused and app.currentDialog().focus == 0;
                const second = window_focused and app.currentDialog().focus == 1;
                const nodes = [_]ui.AccessibleNode{ if (alert) app.clear_alert.cancel_button.node(first) else app.guides.node(first), if (alert) app.clear_alert.confirm_button.node(second) else app.done.node(second) };
                for (nodes, 0..) |n, i| {
                    if (fresh) a.modal_controls[i] = access.add(a.modal.?, n, @intCast(300 + i)) else access.update(a.modal_controls[i], n);
                }
            }
        } else if (a.modal) |old| {
            access.remove(a.tree.window, old);
            a.modal = null;
        }
        if (kinds[app.page] == .select or app.suggestionPage()) {
            const editable = app.suggestionPage();
            const picker = if (editable) app.suggestions().view() else app.preview_scale;
            if (editable) {
                access.editor(a.specimen.?, &app.suggestions().editor, false);
                access.chez_description(a.specimen.?, if (kinds[app.page] == .autocomplete) "Type a label or choose a suggestion." else app.suggestions().source[app.suggestions().picker.selected].label.ptr);
                if (a.suggestions_revision != app.suggestions().revision) {
                    if (a.select_list) |list| access.remove(a.specimen.?, list);
                    a.select_list = null;
                    a.suggestions_revision = app.suggestions().revision;
                }
            } else access.chez_description(a.specimen.?, picker.options[picker.selected].label.ptr);
            if (picker.opened) {
                const fresh = a.select_list == null;
                if (fresh) a.select_list = access.add(a.specimen.?, .{ .name = if (kinds[app.page] == .autocomplete) "Suggested labels" else if (editable) "Matching clips" else "Resolution options", .role = .list_box, .disabled = false, .focused = false }, 0);
                if (editable and picker.options.len == 0 and fresh) _ = access.add(a.select_list.?, .{ .name = "No matches", .role = .label, .focused = false, .disabled = false }, 0);
                for (picker.options, 0..) |_, i| {
                    const option = picker.optionNode(i, focused and (!editable or app.browsing_suggestions));
                    if (fresh) a.children[i] = access.add(a.select_list.?, option, @intCast(control_id + 1 + i)) else access.update(a.children[i], option);
                }
            } else if (a.select_list) |list| {
                access.remove(a.specimen.?, list);
                a.select_list = null;
            }
        }
        if (kinds[app.page] == .form) {
            if (changed) a.children[0] = access.add(a.specimen.?, app.preset.fieldset.node(), 0);
            for (&app.preset.fieldset.fields, 0..) |*field, i| {
                const nodes = &a.form_fields[i];
                const entry = field.node(focused and !app.preset.button_focus and app.preset.fieldset.current == i);
                const desc = field.description();
                if (changed) {
                    nodes[0] = access.add(a.children[0], field.label.node(), 0);
                    nodes[1] = access.add(a.children[0], entry, 0);
                    nodes[2] = access.add(a.children[0], .{ .name = desc, .role = .label, .disabled = false, .focused = false }, 0);
                    access.chez_label_for(nodes[0], nodes[1], true);
                } else access.update(nodes[1], entry);
                access.chez_field_description(nodes[1], nodes[2], desc.ptr, true);
                access.editor(nodes[1], &field.editor, false);
            }
            const button = app.preset.button.node(focused and app.preset.button_focus);
            if (changed) a.form_button = access.add(a.specimen.?, button, control_id + 1) else access.update(a.form_button, button);
            if (app.saved_preset != null and a.form_result == null) a.form_result = access.add(a.specimen.?, .{ .name = "Preset created", .role = .label, .disabled = false, .focused = false }, 0) else if (app.saved_preset == null and a.form_result != null) {
                access.remove(a.specimen.?, a.form_result.?);
                a.form_result = null;
            }
        }
        if (kinds[app.page] == .fieldset) {
            for (&app.credits.fields, 0..) |*field, i| {
                const j = i * 2;
                const node = field.node(focused and app.credits.current == i);
                if (changed) {
                    a.children[j] = access.add(a.specimen.?, field.label.node(), 0);
                    a.children[j + 1] = access.add(a.specimen.?, node, 0);
                    access.chez_label_for(a.children[j], a.children[j + 1], true);
                } else access.update(a.children[j + 1], node);
                access.editor(a.children[j + 1], &field.editor, false);
            }
        }
        if (app.textPage()) {
            const label = app.fieldLabel();
            const numeric = kinds[app.page] == .number_field;
            const grouped = kinds[app.page] == .input_group;
            const entry = if (kinds[app.page] == .field) app.export_name.node(focused) else if (numeric) app.frames.node(focused) else ui.AccessibleNode{ .name = label.text, .role = .entry, .focused = focused and (!grouped or app.filter.focus == .entry), .disabled = false };
            if (changed) {
                a.children[0] = access.add(a.specimen.?, label.node(), 0);
                a.children[1] = access.add(a.specimen.?, entry, control_id + 1);
                access.chez_label_for(a.children[0], a.children[1], true);
                a.labelled = true;
            } else access.update(a.children[1], entry);
            if (numeric) {
                for ([_]bool{ false, true }, 0..) |up, i| {
                    var button = app.frames.button(up).node(false);
                    button.name = if (up) "Increase frame offset" else "Decrease frame offset";
                    if (changed) a.children[i + 2] = access.add(a.specimen.?, button, @intCast(control_id + 2 + i)) else access.update(a.children[i + 2], button);
                }
            } else if (kinds[app.page] == .field) {
                const desc = app.export_name.description();
                if (changed) a.children[2] = access.add(a.specimen.?, .{ .name = desc, .role = .label, .focused = false, .disabled = false }, 0);
                access.chez_field_description(a.children[1], a.children[2], desc.ptr, true);
                access.editor(a.children[1], &app.export_name.editor, false);
            } else if (grouped) {
                access.editor(a.children[1], &app.filter.editor, false);
                const button = app.filter.action.node(focused and app.filter.focus == .action);
                if (changed) a.children[2] = access.add(a.specimen.?, button, control_id + 2) else access.update(a.children[2], button);
            } else if (kinds[app.page] == .otp_field) access.editor(a.children[1], &app.otp.editor, false) else if (kinds[app.page] == .textarea) access.editor(a.children[1], &app.notes, true) else if (kinds[app.page] == .icon) access.editor(a.children[1], &app.icon_query, false) else access.editor(a.children[1], &app.field, false);
            if (kinds[app.page] == .icon) {
                const results = ui.AccessibleNode{ .name = std.fmt.bufPrintSentinel(&a.icon_results, "{d} icons", .{app.icon_grid.count}, 0) catch "", .role = .label, .disabled = false, .focused = false };
                if (changed) a.children[2] = access.add(a.specimen.?, results, 0) else access.update(a.children[2], results);
            }
        }
        const count = switch (kinds[app.page]) {
            .calendar => @as(usize, app.calendar.cursor.daysInMonth()),
            .date_picker => if (app.date_picker.opened) @as(usize, app.date_picker.calendar.cursor.daysInMonth()) else 0,
            .sidebar => app.sidebar.count(),
            .list_box => app.clips.count(),
            .dock => App.dock_titles.len,
            .property_list => clip_properties.len,
            .scroll_area => app.scroll.visible,
            .toolbar => app.tools.items.len,
            .breadcrumb => app.trail.current + 1,
            .pagination => 3,
            .toggle_group => app.alignment.items.len,
            .segmented_control => app.views.labels.len,
            .radio_group => app.quality.options.len,
            .checkbox_group => app.overlays.options.len,
            .accordion, .collapsible => app.sections().len,
            .tabs => app.tabs.items.len,
            .color_wheel => 2,
            else => 0,
        };
        const rebuild_nav = !changed and (kinds[app.page] == .breadcrumb or app.datePage() or kinds[app.page] == .sidebar) and a.nav_count != count;
        if (rebuild_nav) for (0..a.nav_count) |i| access.remove(a.specimen.?, a.children[i]);
        a.nav_count = count;
        for (0..count) |i| {
            const child = switch (kinds[app.page]) {
                .calendar, .date_picker => blk: {
                    const grid = app.dateGrid();
                    var d = grid.cursor;
                    d.day = @intCast(i + 1);
                    break :blk ui.AccessibleNode{ .role = .toggle_button, .name = d.format(&date_label), .disabled = false, .focused = focused and grid.cursor.day == i + 1, .pressed = if (grid.selected) |chosen| std.meta.eql(chosen, d) else false };
                },
                .list_box => app.clips.child(i, clip_names[i], focused),
                .dock => ui.AccessibleNode{ .name = App.dock_titles[i], .role = .group, .disabled = !app.dock.shown(@intCast(i)), .focused = focused and app.dock_focus == i },
                .property_list => ui.AccessibleNode{ .name = ui.PropertyList.entryName(clip_properties[i], &a.entry_name), .role = .label, .disabled = false, .focused = false },
                .sidebar => ui.AccessibleNode{ .name = app.sidebar.label(i), .role = .toggle_button, .pressed = if (i == 0) app.sidebar.expanded else i == app.sidebar.selected + 1, .disabled = false, .focused = focused and i == app.sidebar.focus },
                .scroll_area => ui.AccessibleNode{ .name = app.scroll.rows[app.scroll.first + i], .role = .label, .disabled = false, .focused = false },
                .toolbar => app.tools.items[i].node(focused and app.tools.focus == i),
                .breadcrumb => ui.AccessibleNode{ .name = app.trail.path[i], .role = if (i == app.trail.current) .label else .link, .disabled = false, .focused = focused and i < app.trail.current and app.trail.focus == i },
                .pagination => ui.AccessibleNode{ .name = App.page_labels[i], .role = .toggle_button, .disabled = false, .focused = focused and app.page_focus == i, .pressed = i == app.paging.current },
                .toggle_group => app.alignment.child(i, focused),
                .segmented_control => app.views.child(i, focused),
                .radio_group => app.quality.child(i, focused),
                .checkbox_group => app.overlays.child(i, focused),
                .accordion, .collapsible => app.sections()[i].node(focused and app.header_index == i and !app.in_body),
                .tabs => app.tabs.tabNode(i, focused and !app.panel_focus),
                .color_wheel => if (i == 0) app.shadows.hueNode("Shadows hue") else app.shadows.amountNode("Shadows amount"),
                else => unreachable,
            };
            if (changed or rebuild_nav) a.children[i] = access.add(a.specimen.?, child, @intCast(control_id + 1 + i)) else access.update(a.children[i], child);
            if (app.disclosurePage()) {
                if (app.sections()[i].expanded) {
                    const detail = app.details[app.detailIndex(i)].node(focused and app.header_index == i and app.in_body);
                    if (a.panels[i]) |panel| access.update(panel, detail) else a.panels[i] = access.add(a.children[i], detail, @intCast(control_id + 10 + i));
                } else if (a.panels[i]) |panel| {
                    access.remove(a.children[i], panel);
                    a.panels[i] = null;
                }
            }
        }
        if (kinds[app.page] == .tabs) {
            const i = app.tabs.selected;
            const info_panel = ui.AccessibleNode{ .role = .tab_panel, .name = app.tabs.items[i].label, .disabled = false, .focused = focused and app.panel_focus };
            if (a.tab_panel) |panel| access.update(panel, info_panel) else {
                const panel = access.add(a.tree.window, info_panel, 0);
                a.tab_panel = panel;
                a.tab_index = i;
                access.chez_tab_panel(a.children[i], panel, true);
                for ([_][:0]const u8{ App.panel_titles[i], App.panel_values[i] }) |text| _ = access.add(panel, .{ .name = text, .role = .label, .disabled = false, .focused = false }, 0);
            }
        }
    }
    fn setValue(ptr: *anyopaque, id: c_uint, value: f64) callconv(.c) void {
        const app: *App = @ptrCast(@alignCast(ptr));
        if (id == control_id + 1 and kinds[app.page] == .number_field) app.frames.set(value) else if (id == control_id and kinds[app.page] == .slider) app.opacity.set(value) else return;
        var event = std.mem.zeroes(s.SDL_Event);
        event.type = s.SDL_EVENT_USER;
        _ = s.SDL_PushEvent(&event);
    }
    fn activate(ptr: *anyopaque, id: c_uint) callconv(.c) bool {
        const app: *App = @ptrCast(@alignCast(ptr));
        if (app.currentDialog().opened) {
            if (id < 300 or id > if (kinds[app.page] == .command) 300 + app.commands.query.control.count else @as(usize, 301)) return false;
            app.dialogAction(id - 300);
        } else if (id >= 1 and id <= kinds.len) {
            app.suggestions().cancel();
            app.browsing_suggestions = false;
            app.preview_scale.cancel();
            if (kinds[app.page] == .field and app.focus == .specimen) _ = app.export_name.validate();
            if (kinds[app.page] == .number_field) app.frames.commit();
            app.page = id - 1;
            app.revealPage();
            app.focus = .catalog;
            app.button.down = false;
        } else if (id >= theme_id and id < theme_id + 2) {
            app.suggestions().cancel();
            app.browsing_suggestions = false;
            app.preview_scale.cancel();
            if (kinds[app.page] == .field and app.focus == .specimen) _ = app.export_name.validate();
            app.appearance.selected = id - theme_id;
            app.focus = .appearance;
        } else if ((kinds[app.page] == .toolbar or kinds[app.page] == .breadcrumb or kinds[app.page] == .pagination) and id > control_id and id <= control_id + 3) {
            app.navAction(id - control_id - 1);
        } else if (kinds[app.page] == .list_box and id > control_id and id <= control_id + app.clips.count()) {
            app.focus = .specimen;
            app.clips.select(app.specimen(), id - control_id - 1);
        } else if (kinds[app.page] == .sidebar and id > control_id and id <= control_id + app.sidebar.count()) {
            app.focus = .specimen;
            app.sidebar.activate(id - control_id - 1);
        } else if (app.menuPage() and app.actions_menu.anchor != null and id > control_id and id <= control_id + 3) {
            app.chooseMenu(id - control_id - 1);
        } else if (app.datePage() and (id == 150 or id == 151)) {
            app.dateGrid().cursor.shiftMonth(if (id == 151) 1 else -1);
            app.focus = .specimen;
        } else if (app.datePage() and id > control_id and id <= control_id + app.dateGrid().cursor.daysInMonth()) {
            app.focus = .specimen;
            app.dateGrid().cursor.day = @intCast(id - control_id);
            app.dateCommit();
        } else if (app.suggestionPage() and id >= control_id) {
            app.focus = .specimen;
            app.browsing_suggestions = false;
            if (id == control_id) {
                if (app.suggestions().picker.opened) app.suggestions().cancel() else app.suggestions().open();
            } else if (!app.suggestions().commit(id - control_id - 1)) return false;
        } else if (kinds[app.page] == .select and id >= control_id) {
            app.focus = .specimen;
            if (id == control_id) {
                if (app.preview_scale.opened) app.preview_scale.cancel() else app.preview_scale.open();
            } else if (!app.preview_scale.commit(id - control_id - 1)) return false;
        } else if (kinds[app.page] == .form and id == control_id + 1) {
            app.submitPreset();
        } else if (kinds[app.page] == .input_group and id == control_id + 2) {
            app.clearFilter();
        } else if (kinds[app.page] == .number_field and (id == control_id + 2 or id == control_id + 3)) {
            app.focus = .specimen;
            app.frames.adjust(id == control_id + 3);
        } else if (id == control_id and app.interactive()) {
            app.focus = .specimen;
            app.key(s.SDLK_RETURN, false);
            app.keyUp(s.SDLK_RETURN);
        } else if (kinds[app.page] == .segmented_control and id > control_id and id <= control_id + app.views.labels.len) {
            app.focus = .specimen;
            app.views.selected = id - control_id - 1;
        } else if (kinds[app.page] == .toggle_group and id > control_id and id <= control_id + app.alignment.items.len) {
            app.focus = .specimen;
            app.alignment.activate(id - control_id - 1);
        } else if (app.choicePage() and id > control_id) {
            const i = id - control_id - 1;
            const applied = if (kinds[app.page] == .radio_group) app.quality.activate(i) else app.overlays.activate(i);
            if (!applied) return false;
            app.focus = .specimen;
        } else if (kinds[app.page] == .tabs and id > control_id) {
            if (!app.tabs.select(id - control_id - 1)) return false;
            app.focus = .specimen;
            app.panel_focus = false;
        } else if (app.disclosurePage() and id > control_id) {
            const body = id >= control_id + 10;
            const i = id - control_id - if (body) @as(c_uint, 10) else 1;
            if (i >= app.sections().len or (body and !app.sections()[i].expanded)) return false;
            app.disclosureActivate(i, body);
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
    if (!s.TTF_Init()) return sdlError();
    defer s.TTF_Quit();
    const surface = try backend.Surface.init(.{ .title = "ChezUI / Component explorer", .width = w, .height = h, .min_width = 620, .min_height = 400, .font_path = s.SDL_getenv("CHEZUI_FONT"), .titlebar = .integrated });
    defer surface.deinit();
    const window = surface.window;
    const renderer = surface.renderer;
    const shader = surface.shader;
    var items = [_]ui.Toggle{ .{ .label = "Left", .pressed = true }, .{ .label = "Center" }, .{ .label = "Right" } };
    var quality = [_]ui.ChoiceOption{ .{ .label = "Full resolution", .checked = true }, .{ .label = "Proxy media", .disabled = true }, .{ .label = "Half resolution" } };
    var overlays = [_]ui.ChoiceOption{ .{ .label = "Safe margins", .checked = true }, .{ .label = "Tracking points", .disabled = true }, .{ .label = "Grid lines" } };
    var app: App = .{ .width = w, .height = h, .alignment = .{ .name = "Alignment", .items = &items }, .quality = ui.RadioGroup.init("Playback quality", &quality), .overlays = ui.CheckboxGroup.init("Viewer overlays", &overlays) };
    // The lights sit on the wordmark's center line.
    surface.placeWindowControls(16, 32);
    if (surface.windowControls()) |bounds| app.window_controls.bounds = bounds;
    surface.dragWith(&app, App.draggable);
    if (capture and args.len >= 7) {
        for (kinds, 0..) |kind, i| {
            if (std.mem.eql(u8, kind.title(), args[6])) {
                app.page = i;
                break;
            }
        } else return error.UnknownComponent;
        if (args.len >= 9 and app.disclosurePage() and std.mem.eql(u8, args[8], "open")) app.disclosureActivate(0, false);
        if (args.len >= 9 and app.modalPage() and std.mem.eql(u8, args[8], "open")) {
            app.focus = .specimen;
            app.openDialog();
        }
        if (args.len >= 9 and kinds[app.page] == .select and std.mem.eql(u8, args[8], "open")) {
            app.focus = .specimen;
            app.preview_scale.open();
            app.preview_scale.move(true);
        }
        if (args.len >= 9 and app.suggestionPage() and std.mem.eql(u8, args[8], "filtered")) {
            app.focus = .specimen;
            try app.suggestions().insert(if (kinds[app.page] == .autocomplete) "scene" else "inter");
            app.suggestions().move(true);
            app.browsing_suggestions = true;
        }
        if (args.len >= 9 and kinds[app.page] == .field and std.mem.eql(u8, args[8], "invalid")) {
            _ = app.export_name.validate();
            app.focus = .specimen;
        }
        if (args.len >= 9 and kinds[app.page] == .form and std.mem.eql(u8, args[8], "invalid")) app.submitPreset();
        if (args.len >= 9 and std.mem.eql(u8, args[8], "collapsed")) app.sidebar.expanded = false;
        if (args.len >= 9 and std.mem.eql(u8, args[8], "scrolled")) {
            app.focus = .specimen;
            app.keyboard_focus = true;
            app.clips.select(.{ .x = 0, .y = 0, .w = 400, .h = 216 }, 6);
        }
        if (args.len >= 9 and std.mem.eql(u8, args[8], "selected")) {
            app.focus = .specimen;
            app.field.edge(true, false, true);
            app.field.step(false, true, true);
            app.calendar.selected = .{ .year = 2026, .month = 11, .day = 13 };
            app.date_picker.calendar.selected = app.calendar.selected;
            app.keyboard_focus = true;
            // From "on" in the first line to "the" in the second, crossing the line break.
            app.notes.anchor = 5;
            app.notes.caret = 33;
        }
        if (args.len >= 9 and std.mem.eql(u8, args[8], "focused")) {
            if (kinds[app.page] == .otp_field) _ = app.otp.insert("314");
            app.focus = .specimen;
            if (kinds[app.page] == .switch_control) app.toggle.activate();
        }
    }
    var canvas = surface.canvas();
    makeThumbnails(renderer, &app.thumbnails);
    defer for (app.thumbnails) |thumbnail| if (thumbnail) |texture| s.SDL_DestroyTexture(texture);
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
    const ibeam = s.SDL_CreateSystemCursor(s.SDL_SYSTEM_CURSOR_TEXT);
    defer s.SDL_DestroyCursor(ibeam);
    const move_cursor = s.SDL_CreateSystemCursor(s.SDL_SYSTEM_CURSOR_MOVE);
    defer s.SDL_DestroyCursor(move_cursor);
    const columns_cursor = s.SDL_CreateSystemCursor(s.SDL_SYSTEM_CURSOR_EW_RESIZE);
    defer s.SDL_DestroyCursor(columns_cursor);
    const rows_cursor = s.SDL_CreateSystemCursor(s.SDL_SYSTEM_CURSOR_NS_RESIZE);
    defer s.SDL_DestroyCursor(rows_cursor);
    defer s.SDL_DestroyCursor(hand);
    var previous = s.SDL_GetTicks();
    var dirty = true;
    var last_present: u64 = 0;
    var last_cursor: ?*s.SDL_Cursor = null;
    var last_row: ?usize = null;
    const trace_frames = s.SDL_getenv("CHEZUI_TRACE_FRAMES") != null;
    // Prints how far each presented frame trails the newest pointer motion in it,
    // and where the frame's time went.
    const trace_input = s.SDL_getenv("CHEZUI_TRACE_INPUT") != null;
    var newest_motion_ns: u64 = 0;
    var events_since_present: u32 = 0;
    var handle_ns: u64 = 0;
    var draw_ns: u64 = 0;
    const motion = s.SDL_getenv("CHEZUI_REDUCED_MOTION");
    app.reduced_motion = motion != null and std.mem.eql(u8, std.mem.span(motion), "1");
    // Captures settle every transition unless CHEZUI_CAPTURE_MS asks for a frame partway through.
    const capture_ms: ?u64 = if (s.SDL_getenv("CHEZUI_CAPTURE_MS")) |value| try std.fmt.parseInt(u64, std.mem.span(value), 10) else null;
    var virtual_now: u64 = 1000;
    var capture_ready = false;
    var capture_stepped = false;
    if (capture) previous = virtual_now;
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
        const height: i32 = @intFromFloat(@as(f32, @floatFromInt(ph)) / canvas.density);
        if (app.height != height or capture) {
            app.height = height;
            app.revealPage();
        }
        _ = s.SDL_SetRenderScale(renderer, canvas.density, canvas.density);
        if (capture and args.len >= 6 and std.mem.eql(u8, args[5], "light")) app.appearance.selected = 1;
        if (capture and args.len >= 9 and std.mem.eql(u8, args[8], "hover")) {
            const box = app.specimen();
            app.pointer_x = box.x + 15;
            app.pointer_y = box.y + box.h - 15;
            if (app.datePage()) {
                // Rest on the second week's Wednesday.
                const grid = app.dateBounds();
                app.pointer_x = grid.x + 3 * ui.Calendar.cell + 18;
                app.pointer_y = grid.y + 3 * ui.Calendar.cell + 4 + 18;
                app.date_hover = app.dateGrid().hit(grid, app.pointer_x, app.pointer_y);
            }
            app.reduced_motion = true;
        }
        const clickable = app.pointer(app.pointer_x, app.pointer_y);
        const edit_bounds = if (kinds[app.page] == .input_group) app.filter.editRect(app.specimen()) else if (kinds[app.page] == .number_field) ui.NumberField.editRect(app.specimen()) else app.specimen();
        const over_credit = kinds[app.page] == .fieldset and for (0..app.credits.fields.len) |i| {
            if (app.credits.editRect(app.specimen(), i).contains(app.pointer_x, app.pointer_y)) break true;
        } else false;
        const over_form = kinds[app.page] == .form and for (0..app.preset.fieldset.fields.len) |i| {
            if (app.preset.fieldset.editRect(app.specimen(), i).contains(app.pointer_x, app.pointer_y)) break true;
        } else false;
        const over_search = kinds[app.page] == .command and app.commands.dialog.opened and app.textBounds().contains(app.pointer_x, app.pointer_y);
        const dock_divider: ?ui.Dock.Divider = if (kinds[app.page] != .dock) null else if (app.dock_press) |press| (if (press == .divider) press.divider else null) else app.dock_divider;
        const dock_moving = kinds[app.page] == .dock and (app.dockHeld() != null or (app.dock_press == null and app.dockTitleAt(app.pointer_x, app.pointer_y) != null));
        const cursor = if (dock_divider) |divider| (if (app.dock.axis(divider) == .row) columns_cursor else rows_cursor) else if (dock_moving) move_cursor else if (over_search or over_credit or over_form or ((app.textPage() or app.suggestionPage()) and edit_bounds.contains(app.pointer_x, app.pointer_y))) ibeam else if (clickable or (app.textPage() and app.labelRect().contains(app.pointer_x, app.pointer_y))) hand else s.SDL_GetDefaultCursor();
        if (cursor != null and cursor != last_cursor) {
            _ = s.SDL_SetCursor(cursor);
            last_cursor = cursor;
        }
        const editing = !capture and ((kinds[app.page] == .command and app.commands.dialog.opened) or app.suggestionPage() or app.textPage() or kinds[app.page] == .fieldset or (kinds[app.page] == .form and !app.preset.button_focus)) and app.focus == .specimen and (kinds[app.page] != .input_group or app.filter.focus == .entry) and s.SDL_GetWindowFlags(window) & s.SDL_WINDOW_INPUT_FOCUS != 0;
        if (editing != s.SDL_TextInputActive(window)) {
            if (editing) {
                _ = s.SDL_StartTextInput(window);
            } else _ = s.SDL_StopTextInput(window);
        }
        const hover_row: ?usize = for (0..kinds.len) |i| {
            if (app.row(i).contains(app.pointer_x, app.pointer_y)) break i;
        } else null;
        dirty = dirty or hover_row != last_row;
        last_row = hover_row;
        const now = if (capture) virtual_now else s.SDL_GetTicks();
        const instant = app.reduced_motion or (capture and capture_ms == null);
        const before = app.hover;
        var animating = app.animate(now - previous);
        const reveal = app.window_controls.reveal.value;
        animating = app.window_controls.advance(now - previous, instant) or animating;
        dirty = dirty or reveal != app.window_controls.reveal.value;
        if (app.context_hold) |hold| {
            if (kinds[app.page] != .context_menu) app.context_hold = null else if (now >= hold.deadline) {
                ui.ContextMenu.open(&app.actions_menu, hold.x, hold.y);
                app.focus = .specimen;
                app.context_hold = null;
                app.held_open = true;
                dirty = true;
            } else animating = true;
        }
        if (app.floating_page != app.page) {
            app.actions_menu.anchor = null;
            app.date_picker.opened = false;
            app.floating.opened = false;
            app.toast.dismiss();
            app.toast.reveal.set(0);
            app.hint.reset();
            app.floating.reveal.set(0);
            app.hint_dismissed = false;
            app.floating_page = app.page;
        }
        // "next" steps a control after its first settled frame, to capture the transition between values.
        if (capture and capture_ready and !capture_stepped and args.len >= 9 and std.mem.eql(u8, args[8], "next")) {
            capture_stepped = true;
            app.views.move(true);
            app.opacity.set(app.opacity.range.value + 40);
        }
        if (capture and !capture_ready and app.menuPage() and args.len >= 9 and std.mem.eql(u8, args[8], "open")) {
            app.focus = .specimen;
            app.actions_menu.open(app.specimen());
        }
        if (capture and !capture_ready and kinds[app.page] == .date_picker and args.len >= 9 and std.mem.eql(u8, args[8], "open")) {
            app.focus = .specimen;
            app.date_picker.open();
        }
        if (capture and !capture_ready and app.floatingPage() and args.len >= 9 and std.mem.eql(u8, args[8], "open")) {
            app.focus = .specimen;
            app.floating.opened = true;
            app.hint.open = true;
            app.toast.show();
        }
        const window_focused = s.SDL_GetWindowFlags(window) & s.SDL_WINDOW_INPUT_FOCUS != 0;
        if (app.floatingPage()) {
            if (app.hint.update(now, app.hintHovered(), app.focus == .specimen and app.keyboard_focus, if (kinds[app.page] == .tooltip) ui.duration.tooltip_delay else ui.duration.preview_open_delay, if (kinds[app.page] == .tooltip) 0 else ui.duration.preview_close_delay)) dirty = true;
            animating = animating or app.hint.pending != null;
            const old = app.floating.reveal.value;
            animating = app.floating.advance(kinds[app.page] != .toast and app.floatVisible(), now - previous, instant) or animating;
            dirty = dirty or old != app.floating.reveal.value;
        }
        if (kinds[app.page] == .toast) {
            const old = app.toast;
            // Base UI pauses toast timers while hovered or while the window is in the background.
            const paused = app.toastRect().contains(app.pointer_x, app.pointer_y) or (!window_focused and !capture);
            animating = app.toast.advance(now - previous, paused, instant) or animating;
            dirty = dirty or !std.meta.eql(old, app.toast);
        }
        if (kinds[app.page] == .date_picker) {
            const old = app.date_pop.reveal.value;
            animating = app.date_pop.advance(app.date_picker.opened, now - previous, instant) or animating;
            dirty = dirty or old != app.date_pop.reveal.value;
        }
        if (kinds[app.page] == .progress and !(capture and capture_ms == null)) {
            // A simulated export: Coss animates each progress change over 500 ms.
            if (app.export_next == 0) app.export_next = now + 1400;
            if (now >= app.export_next) {
                app.export_target = if (app.export_target >= 1) 0.08 else @min(1, app.export_target + 0.14);
                app.export_next = now + @as(u64, if (app.export_target >= 1) 2200 else 1400);
            }
            const old = app.export_bar.value;
            _ = app.export_bar.advance(app.export_target, now - previous, ui.duration.progress, instant);
            dirty = dirty or old != app.export_bar.value;
            animating = true;
        }
        if (kinds[app.page] == .scroll_area) {
            const old = app.scroll;
            animating = app.scroll.advance(now - previous, app.specimen().contains(app.pointer_x, app.pointer_y), instant) or animating;
            dirty = dirty or !std.meta.eql(old.position, app.scroll.position) or !std.meta.eql(old.bar, app.scroll.bar);
        }
        if (kinds[app.page] == .list_box) {
            const old = app.clips.list.scroll.value;
            animating = app.clips.advance(app.specimen(), now - previous, instant) or animating;
            dirty = dirty or old != app.clips.list.scroll.value;
        }
        if (kinds[app.page] == .dock and app.dock.advance(app.dockHeld(), now - previous, instant)) {
            animating = true;
            dirty = true;
        }
        if (kinds[app.page] == .icon) {
            app.refreshIcons();
            const old = app.icon_grid.scroll.value;
            animating = app.icon_grid.advance(app.iconGrid(), now - previous, instant) or animating;
            if (old != app.icon_grid.scroll.value) {
                // The grid moved under a resting pointer.
                app.icon_hover = app.iconAt(app.pointer_x, app.pointer_y);
                dirty = true;
            }
        }
        if (kinds[app.page] == .sidebar) {
            const old = app.sidebar.open.value;
            animating = app.sidebar.advance(now - previous, instant) or animating;
            dirty = dirty or old != app.sidebar.open.value;
        }
        if (kinds[app.page] == .slider) {
            const old_grip = app.opacity.grip.value;
            const old_shown = app.opacity.shown.value;
            animating = app.opacity.advance(now - previous, instant) or animating;
            dirty = dirty or old_grip != app.opacity.grip.value or old_shown != app.opacity.shown.value;
        }
        for ([_]*ui.SegmentedControl{ &app.appearance, &app.views }) |control| {
            const old = control.indicator.value;
            animating = control.advance(now - previous, instant) or animating;
            dirty = dirty or old != control.indicator.value;
        }

        if ((kinds[app.page] == .spinner or kinds[app.page] == .skeleton) and !app.reduced_motion and !(capture and capture_ms == null)) {
            const tick = now;
            dirty = dirty or app.loading_tick != tick;
            app.loading_tick = tick;
            animating = true;
        }
        if (app.modalPage()) {
            const old_reveal = app.currentDialog().reveal.value;
            const old_offset = app.drawer.offset.value;
            const old_size = app.drawer.size.value;
            const moving = if (kinds[app.page] == .drawer) app.drawer.advance(now - previous, instant) else app.currentDialog().advance(now - previous, instant);
            dirty = dirty or old_reveal != app.currentDialog().reveal.value or old_offset != app.drawer.offset.value or old_size != app.drawer.size.value;
            animating = animating or moving;
        }
        if (kinds[app.page] == .select or app.suggestionPage()) {
            const picker = if (app.suggestionPage()) &app.suggestions().picker else &app.preview_scale;
            const old = picker.reveal.value;
            // Coss select and combobox popups appear and disappear without transitions.
            const moving = picker.reveal.advance(if (picker.opened) 1 else 0, now - previous, 0, instant);
            animating = animating or moving;
            dirty = dirty or old != picker.reveal.value;
        }
        if (kinds[app.page] == .checkbox) {
            const old = app.checkbox.stroke.value;
            const moving = app.checkbox.advance(now - previous, instant);
            animating = animating or moving;
            dirty = dirty or old != app.checkbox.stroke.value;
        }
        if (kinds[app.page] == .checkbox_group) for (app.overlays.options) |*option| {
            const old = option.stroke.value;
            const moving = option.stroke.advance(if (option.checked) 1 else 0, now - previous, 185, instant);
            animating = animating or moving;
            dirty = dirty or old != option.stroke.value;
        };
        if (kinds[app.page] == .switch_control) {
            const old = app.toggle;
            const moving = app.toggle.advance(now - previous, instant);
            animating = animating or moving;
            dirty = dirty or !std.meta.eql(old, app.toggle);
        }
        if (kinds[app.page] == .tabs) {
            const old = app.tabs.indicator.value;
            const moving = app.tabs.advance(now - previous, instant);
            dirty = dirty or old != app.tabs.indicator.value;
            animating = animating or moving;
        }
        if (app.disclosurePage()) {
            const sections_list: []ui.Collapsible = if (kinds[app.page] == .accordion) &app.export_sections else &app.clip_details;
            for (sections_list) |*section| {
                const old = section.reveal.value;
                const moving = section.advance(now - previous, instant);
                animating = animating or moving;
                dirty = dirty or old != section.reveal.value;
            }
        }
        dirty = dirty or !std.mem.eql(f32, &before, &app.hover);
        previous = now;
        const present = dirty and (capture or last_present == 0 or now - last_present >= 16);
        const draw_start = s.SDL_GetTicksNS();
        if (present) app.draw(canvas);
        draw_ns += s.SDL_GetTicksNS() - draw_start;
        if (capture) {
            capture_ready = true;
            if (capture_ms) |ms| if (virtual_now - 1000 < ms) {
                virtual_now += 16;
                continue;
            };
            app.draw(canvas);
            const frame = s.SDL_RenderReadPixels(renderer, null) orelse return sdlError();
            defer s.SDL_DestroySurface(frame);
            if (!s.SDL_SavePNG(frame, args[2].ptr)) return sdlError();
            std.debug.print("Captured {d}x{d}: {s}\n", .{ pw, ph, args[2] });
            return;
        }
        if (present) {
            const present_start = s.SDL_GetTicksNS();
            if (!s.SDL_RenderPresent(renderer)) return sdlError();
            const present_ns = s.SDL_GetTicksNS() - present_start;
            const sync_start = s.SDL_GetTicksNS();
            if (accessibility) |*a| a.sync(&app, s.SDL_GetWindowFlags(window) & s.SDL_WINDOW_INPUT_FOCUS != 0);
            const sync_ns = s.SDL_GetTicksNS() - sync_start;
            if (trace_input) std.debug.print("frame handle-us {d} draw-us {d} present-us {d} sync-us {d}\n", .{ handle_ns / 1000, draw_ns / 1000, present_ns / 1000, sync_ns / 1000 });
            handle_ns = 0;
            draw_ns = 0;
            if (trace_frames) std.debug.print("present {d}\n", .{now});
            if (trace_input and newest_motion_ns != 0) {
                std.debug.print("input-lag-us {d} events {d}\n", .{ (s.SDL_GetTicksNS() - newest_motion_ns) / 1000, events_since_present });
                newest_motion_ns = 0;
            }
            events_since_present = 0;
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
        // Handle everything queued before the next frame, so a burst of pointer
        // motion costs one frame instead of falling behind.
        var pending = true;
        const handle_start = s.SDL_GetTicksNS();
        defer handle_ns += s.SDL_GetTicksNS() - handle_start;
        while (pending) : (pending = s.SDL_PollEvent(&event)) {
            events_since_present += 1;
            dirty = dirty or switch (event.type) {
                s.SDL_EVENT_WINDOW_EXPOSED, s.SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED, s.SDL_EVENT_WINDOW_DISPLAY_SCALE_CHANGED, s.SDL_EVENT_WINDOW_FOCUS_GAINED, s.SDL_EVENT_WINDOW_FOCUS_LOST, s.SDL_EVENT_USER, s.SDL_EVENT_KEY_DOWN, s.SDL_EVENT_KEY_UP, s.SDL_EVENT_MOUSE_BUTTON_DOWN, s.SDL_EVENT_MOUSE_BUTTON_UP => true,
                else => false,
            };
            switch (event.type) {
                s.SDL_EVENT_MOUSE_WHEEL => if (kinds[app.page] == .list_box and app.specimen().contains(app.pointer_x, app.pointer_y) and event.wheel.y != 0) {
                    app.clips.wheel(app.specimen(), event.wheel.y);
                    dirty = true;
                } else if (kinds[app.page] == .icon and app.iconGrid().contains(app.pointer_x, app.pointer_y) and event.wheel.y != 0) {
                    app.icon_grid.wheel(app.iconGrid(), event.wheel.y);
                    dirty = true;
                } else if (kinds[app.page] == .scroll_area and app.specimen().contains(app.pointer_x, app.pointer_y) and event.wheel.y != 0) {
                    app.scroll.scroll(event.wheel.y < 0, 1);
                    dirty = true;
                } else if (!app.currentDialog().opened and app.pointer_x >= 0 and app.pointer_x < 212 and event.wheel.y != 0) {
                    const old = app.first_row;
                    app.first_row = if (event.wheel.y > 0) old -| 1 else @min(old + 1, kinds.len - app.capacity());
                    dirty = dirty or old != app.first_row;
                },
                s.SDL_EVENT_MOUSE_MOTION => if (s.SDL_ConvertEventToRenderCoordinates(renderer, &event)) {
                    newest_motion_ns = event.motion.timestamp;
                    const visible = app.floatVisible();
                    const was_over = app.specimen().contains(app.pointer_x, app.pointer_y);
                    _ = app.pointer(@intFromFloat(@floor(event.motion.x)), @intFromFloat(@floor(event.motion.y)));
                    // The list's scrollbar follows the pointer, and a held bar scrolls with it.
                    if (app.scrolledList()) |scrolled| {
                        if (scrolled.list.bar.dragging()) {
                            scrolled.list.dragBar(scrolled.r, app.pointer_y);
                            dirty = true;
                            continue;
                        }
                        if (scrolled.list.pointBar(scrolled.r, app.pointer_x, app.pointer_y)) dirty = true;
                    }
                    if (app.window_controls.point(app.wordmark(), app.pointer_x, app.pointer_y)) {
                        if (surface.windowControls()) |bounds| app.window_controls.bounds = bounds;
                        surface.showWindowControls(app.window_controls.hovered, app.reduced_motion);
                        dirty = true;
                    }
                    if (app.context_hold) |hold| if (@abs(hold.x - app.pointer_x) > 6 or @abs(hold.y - app.pointer_y) > 6) {
                        app.context_hold = null;
                    };
                    if (!was_over and app.specimen().contains(app.pointer_x, app.pointer_y)) app.hint_dismissed = false;
                    dirty = dirty or visible != app.floatVisible();
                    if (app.menuPage() and app.actions_menu.anchor != null) {
                        for (app.actions_menu.labels, 0..) |_, i| if (app.actions_menu.row(app.viewport(), i).contains(app.pointer_x, app.pointer_y)) {
                            dirty = dirty or app.actions_menu.active != i;
                            app.actions_menu.active = i;
                            break;
                        };
                    }
                    if (app.drawer.drag_start != null) {
                        app.drawer.move(app.pointer_y);
                        dirty = true;
                    }
                    if (app.text_drag) {
                        const field = app.textBounds();
                        const x = std.math.clamp(app.pointer_x, field.x, field.x + field.w - 1);
                        // Above or below a single-line field selects to its start or end.
                        const y = std.math.clamp(app.pointer_y, field.y, field.y + field.h - 1);
                        _ = app.placeText(canvas, if (kinds[app.page] != .textarea and app.pointer_y < field.y) field.x else if (kinds[app.page] != .textarea and app.pointer_y >= field.y + field.h) field.x + field.w - 1 else x, y, true, 1);
                        dirty = true;
                    }
                    if (app.scroll.grab != null) {
                        app.scroll.drag(app.specimen(), app.pointer_y);
                        dirty = true;
                    }
                    if (kinds[app.page] == .select) if (app.preview_scale.hit(app.preview_scale.popup(app.specimen(), app.height - 8), app.pointer_x, app.pointer_y)) |i| {
                        dirty = dirty or i != app.preview_scale.active;
                        app.preview_scale.active = i;
                    };
                    if (kinds[app.page] == .dock) dirty = app.dockPointer() or dirty;
                    if (kinds[app.page] == .icon) {
                        const over = app.iconAt(app.pointer_x, app.pointer_y);
                        dirty = dirty or !std.meta.eql(over, app.icon_hover);
                        app.icon_hover = over;
                    }
                    if (kinds[app.page] == .list_box) {
                        const over = app.clips.hit(app.specimen(), app.pointer_x, app.pointer_y);
                        dirty = dirty or !std.meta.eql(over, app.clip_hover);
                        app.clip_hover = over;
                    }
                    if (app.datePage()) {
                        const shown = kinds[app.page] == .calendar or app.date_picker.opened;
                        const over = if (shown) app.dateGrid().hit(app.dateBounds(), app.pointer_x, app.pointer_y) else null;
                        dirty = dirty or !std.meta.eql(over, app.date_hover);
                        app.date_hover = over;
                    }
                    // Hovering a suggestion highlights it as the arrow keys do, so Enter accepts it.
                    if (app.suggestionPage()) if (app.suggestions().view().hit(app.suggestions().popup(app.specimen(), app.height - 8), app.pointer_x, app.pointer_y)) |i| {
                        dirty = dirty or i != app.suggestions().cursor or !app.browsing_suggestions;
                        app.suggestions().cursor = i;
                        app.browsing_suggestions = true;
                    };
                    if (kinds[app.page] == .slider) {
                        const old = app.opacity.range.value;
                        app.opacity.drag(app.specimen(), app.pointer_x);
                        dirty = dirty or old != app.opacity.range.value;
                    }
                    if (kinds[app.page] == .color_wheel and app.shadows.dragging) {
                        app.shadows.drag(app.specimen(), app.pointer_x, app.pointer_y);
                        dirty = true;
                    }
                    if (kinds[app.page] == .curve_editor and app.curve_editor.dragging) {
                        app.curve_editor.drag(app.specimen(), &app.tone, app.pointer_x, app.pointer_y);
                        dirty = true;
                    }
                },
                s.SDL_EVENT_WINDOW_MOUSE_LEAVE => {
                    if (app.window_controls.leave()) {
                        surface.showWindowControls(false, app.reduced_motion);
                        dirty = true;
                    }
                    app.date_hover = null;
                    const visible = app.floatVisible();
                    _ = app.pointer(-1, -1);
                    dirty = dirty or visible != app.floatVisible();
                },
                s.SDL_EVENT_QUIT => return,
                s.SDL_EVENT_TEXT_INPUT => if (editing and event.text.text != null) {
                    if (kinds[app.page] == .command) {
                        app.commands.query.control.insert(std.mem.span(event.text.text)) catch continue;
                        dirty = true;
                        continue;
                    }
                    if (kinds[app.page] == .otp_field) {
                        dirty = app.otp.insert(std.mem.span(event.text.text)) or dirty;
                        continue;
                    }
                    if (app.suggestionPage()) {
                        app.suggestions().insert(std.mem.span(event.text.text)) catch continue;
                        app.browsing_suggestions = false;
                        dirty = true;
                        continue;
                    }
                    if (kinds[app.page] == .form) {
                        app.preset.fieldset.fields[app.preset.fieldset.current].editor.insert(std.mem.span(event.text.text)) catch continue;
                        dirty = true;
                        continue;
                    }
                    if (kinds[app.page] == .fieldset) {
                        app.credits.fields[app.credits.current].editor.insert(std.mem.span(event.text.text)) catch continue;
                        dirty = true;
                        continue;
                    }
                    if (kinds[app.page] == .field) app.export_name.editor.insert(std.mem.span(event.text.text)) catch continue else if (kinds[app.page] == .input_group) app.filter.editor.insert(std.mem.span(event.text.text)) catch continue else if (kinds[app.page] == .number_field) app.frames.insert(std.mem.span(event.text.text)) else if (kinds[app.page] == .textarea) app.notes.insert(std.mem.span(event.text.text)) catch continue else if (kinds[app.page] == .icon) app.icon_query.insert(std.mem.span(event.text.text)) catch continue else app.field.insert(std.mem.span(event.text.text)) catch continue;
                    dirty = true;
                },
                s.SDL_EVENT_KEY_DOWN => if (blk: {
                    app.mods = event.key.mod;
                    break :blk editing;
                } and kinds[app.page] == .textarea and (event.key.key == s.SDLK_UP or event.key.key == s.SDLK_DOWN)) {
                    app.keyboard_focus = true;
                    app.notes.vertical(canvas, app.specimen().w - 28, event.key.key == s.SDLK_DOWN, event.key.mod & s.SDL_KMOD_SHIFT != 0);
                } else if (!event.key.repeat or ((app.textPage() or app.datePage() or kinds[app.page] == .slider) and app.focus == .specimen and event.key.key != s.SDLK_TAB)) app.key(event.key.key, event.key.mod & s.SDL_KMOD_SHIFT != 0),
                s.SDL_EVENT_KEY_UP => app.keyUp(event.key.key),
                s.SDL_EVENT_WINDOW_FOCUS_LOST => {
                    app.pressed_modal = null;
                    app.context_hold = null;
                    app.held_open = false;
                    app.scroll.grab = null;
                    app.drawer.drag_start = null;
                    app.toggle.press(false);
                    if (app.text_drag) {
                        app.text_drag = false;
                        _ = s.SDL_CaptureMouse(false);
                    }
                    app.suggestions().cancel();
                    app.browsing_suggestions = false;
                    app.preview_scale.cancel();
                    app.preset.button.down = false;
                    if (kinds[app.page] == .field and app.focus == .specimen) _ = app.export_name.validate();
                    app.filter.action.down = false;
                    if (kinds[app.page] == .number_field) app.frames.commit();
                    app.button.down = false;
                    app.opacity.dragging = false;
                    app.shadows.end();
                    app.curve_editor.end();
                    _ = s.SDL_CaptureMouse(false);
                },
                s.SDL_EVENT_MOUSE_BUTTON_DOWN => {
                    // A press on a list's scrollbar picks it up, and does nothing else.
                    if (event.button.button == s.SDL_BUTTON_LEFT) if (app.scrolledList()) |scrolled| {
                        var press = event;
                        if (s.SDL_ConvertEventToRenderCoordinates(renderer, &press) and scrolled.list.beginBar(scrolled.r, @intFromFloat(@floor(press.button.x)), @intFromFloat(@floor(press.button.y)))) {
                            dirty = true;
                            continue;
                        }
                    };
                    if (event.button.button == s.SDL_BUTTON_LEFT) {
                        var press = event;
                        app.press_target = if (s.SDL_ConvertEventToRenderCoordinates(renderer, &press)) app.pressTarget(@intFromFloat(@floor(press.button.x)), @intFromFloat(@floor(press.button.y))) else null;
                    }
                    if (event.button.button == s.SDL_BUTTON_LEFT and (!app.currentDialog().opened or kinds[app.page] == .command) and blk: {
                        var press = event;
                        if (!s.SDL_ConvertEventToRenderCoordinates(renderer, &press)) break :blk false;
                        const extend = s.SDL_GetModState() & s.SDL_KMOD_SHIFT != 0;
                        break :blk app.placeText(canvas, @intFromFloat(@floor(press.button.x)), @intFromFloat(@floor(press.button.y)), extend, press.button.clicks);
                    }) {
                        // Fields take focus on press, so a selection dragged outside still lands in a focused field.
                        if (kinds[app.page] != .command) app.focus = .specimen;
                        app.keyboard_focus = false;
                        if (kinds[app.page] == .input_group) app.filter.focus = .entry;
                        if (kinds[app.page] == .form) app.preset.button_focus = false;
                        // Single presses start a drag selection; double and triple clicks keep their word or line.
                        if (event.button.clicks == 1) {
                            app.text_drag = true;
                            _ = s.SDL_CaptureMouse(true);
                        }
                    } else if (event.button.button == s.SDL_BUTTON_RIGHT and kinds[app.page] == .context_menu and s.SDL_ConvertEventToRenderCoordinates(renderer, &event)) {
                        const x: i32 = @intFromFloat(event.button.x);
                        const y: i32 = @intFromFloat(event.button.y);
                        if (app.specimen().contains(x, y)) {
                            app.focus = .specimen;
                            ui.ContextMenu.open(&app.actions_menu, x, y);
                        }
                    } else if (event.button.button == s.SDL_BUTTON_LEFT and kinds[app.page] == .context_menu and app.actions_menu.anchor == null and s.SDL_ConvertEventToRenderCoordinates(renderer, &event)) {
                        const x: i32 = @intFromFloat(event.button.x);
                        const y: i32 = @intFromFloat(event.button.y);
                        if (app.specimen().contains(x, y)) app.context_hold = .{ .x = x, .y = y, .deadline = s.SDL_GetTicks() + 500 };
                    } else if (event.button.button == s.SDL_BUTTON_LEFT and app.currentDialog().opened and s.SDL_ConvertEventToRenderCoordinates(renderer, &event)) {
                        const press_x: i32 = @intFromFloat(event.button.x);
                        const press_y: i32 = @intFromFloat(event.button.y);
                        const on_control = for (0..2) |i| {
                            if (app.dialogControl(i).contains(press_x, press_y)) break true;
                        } else false;
                        if (kinds[app.page] == .drawer and app.modalBounds().contains(press_x, press_y) and !on_control) {
                            app.drawer.begin(@intFromFloat(event.button.y));
                            _ = s.SDL_CaptureMouse(true);
                        }
                        app.pressed_modal = for (0..if (kinds[app.page] == .command) app.commands.query.control.count + 1 else @as(usize, 2)) |i| {
                            if (app.dialogControl(i).contains(@intFromFloat(event.button.x), @intFromFloat(event.button.y))) break i;
                        } else null;
                    } else if (event.button.button == s.SDL_BUTTON_LEFT and kinds[app.page] == .button) {
                        if (s.SDL_ConvertEventToRenderCoordinates(renderer, &event) and app.specimen().contains(@intFromFloat(@floor(event.button.x)), @intFromFloat(@floor(event.button.y)))) {
                            app.button.begin();
                            app.focus = .specimen;
                        }
                    } else if (event.button.button == s.SDL_BUTTON_LEFT and kinds[app.page] == .form and s.SDL_ConvertEventToRenderCoordinates(renderer, &event)) {
                        if (app.preset.buttonRect(app.specimen()).contains(@intFromFloat(event.button.x), @intFromFloat(event.button.y))) {
                            app.preset.button.begin();
                            app.preset.button_focus = true;
                            app.focus = .specimen;
                            app.keyboard_focus = false;
                        }
                    } else if (event.button.button == s.SDL_BUTTON_LEFT and kinds[app.page] == .input_group and s.SDL_ConvertEventToRenderCoordinates(renderer, &event)) {
                        if (app.filter.actionRect(app.specimen()).contains(@intFromFloat(event.button.x), @intFromFloat(event.button.y))) {
                            app.filter.action.begin();
                            app.focus = .specimen;
                            app.filter.focus = .action;
                            app.keyboard_focus = false;
                        }
                    } else if (event.button.button == s.SDL_BUTTON_LEFT and kinds[app.page] == .icon and s.SDL_ConvertEventToRenderCoordinates(renderer, &event) and app.iconAt(@intFromFloat(event.button.x), @intFromFloat(event.button.y)) != null) {
                        app.copyIcon(app.iconAt(@intFromFloat(event.button.x), @intFromFloat(event.button.y)).?);
                    } else if (event.button.button == s.SDL_BUTTON_LEFT and kinds[app.page] == .scroll_area and s.SDL_ConvertEventToRenderCoordinates(renderer, &event)) {
                        if (app.scroll.begin(app.specimen(), @intFromFloat(event.button.x), @intFromFloat(event.button.y))) {
                            app.focus = .specimen;
                            _ = s.SDL_CaptureMouse(true);
                        }
                    } else if (event.button.button == s.SDL_BUTTON_LEFT and kinds[app.page] == .switch_control and s.SDL_ConvertEventToRenderCoordinates(renderer, &event)) {
                        if (app.specimen().contains(@intFromFloat(event.button.x), @intFromFloat(event.button.y))) app.toggle.press(true);
                    } else if (event.button.button == s.SDL_BUTTON_LEFT and kinds[app.page] == .dock and s.SDL_ConvertEventToRenderCoordinates(renderer, &event)) {
                        if (app.dockPress(@intFromFloat(event.button.x), @intFromFloat(event.button.y))) {
                            app.focus = .specimen;
                            app.keyboard_focus = false;
                            _ = s.SDL_CaptureMouse(true);
                        }
                    } else if (event.button.button == s.SDL_BUTTON_LEFT and kinds[app.page] == .slider and s.SDL_ConvertEventToRenderCoordinates(renderer, &event)) {
                        if (app.opacity.begin(app.specimen(), @intFromFloat(event.button.x), @intFromFloat(event.button.y))) {
                            app.focus = .specimen;
                            _ = s.SDL_CaptureMouse(true);
                        }
                    } else if (event.button.button == s.SDL_BUTTON_LEFT and (kinds[app.page] == .color_wheel or kinds[app.page] == .curve_editor) and s.SDL_ConvertEventToRenderCoordinates(renderer, &event)) {
                        // The wheel and the curve follow the pointer from the press.
                        const px: i32 = @intFromFloat(event.button.x);
                        const py: i32 = @intFromFloat(event.button.y);
                        const took = if (kinds[app.page] == .color_wheel)
                            app.shadows.begin(app.specimen(), px, py)
                        else
                            app.curve_editor.begin(app.specimen(), &app.tone, px, py, event.button.clicks >= 2);
                        if (took) {
                            app.focus = .specimen;
                            dirty = true;
                            _ = s.SDL_CaptureMouse(true);
                        }
                    }
                },
                s.SDL_EVENT_MOUSE_BUTTON_UP => if (event.button.button == s.SDL_BUTTON_LEFT) {
                    if (app.scrolledList()) |scrolled| if (scrolled.list.bar.dragging()) {
                        scrolled.list.bar.end();
                        dirty = true;
                        continue;
                    };
                    app.toggle.press(false);
                    // Releasing the button ends a drag selection; later motion only hovers.
                    if (app.text_drag) {
                        app.text_drag = false;
                        _ = s.SDL_CaptureMouse(false);
                    }
                    app.context_hold = null;
                    if (app.held_open) {
                        app.held_open = false;
                        continue;
                    }
                    if (s.SDL_ConvertEventToRenderCoordinates(renderer, &event)) {
                        const x: i32 = @intFromFloat(@floor(event.button.x));
                        const y: i32 = @intFromFloat(@floor(event.button.y));
                        if (app.scroll.grab != null) {
                            app.scroll.drag(app.specimen(), y);
                            app.scroll.grab = null;
                            _ = s.SDL_CaptureMouse(false);
                            continue;
                        }
                        if (app.drawer.drag_start != null) {
                            app.drawer.release();
                            _ = s.SDL_CaptureMouse(false);
                            continue;
                        }
                        if (app.shadows.dragging or app.curve_editor.dragging) {
                            app.shadows.end();
                            app.curve_editor.end();
                            _ = s.SDL_CaptureMouse(false);
                            continue;
                        }
                        if (app.dock_press != null) {
                            app.dockRelease();
                            app.press_target = null;
                            _ = s.SDL_CaptureMouse(false);
                            _ = app.dockPointer();
                            continue;
                        }
                        const target = app.pressTarget(x, y);
                        const same = if (app.press_target) |pressed| std.meta.eql(pressed, target) else false;
                        app.press_target = null;
                        if (app.opacity.dragging) app.opacity.drag(app.specimen(), x) else if (same) app.click(x, y) else {
                            // A press that ends elsewhere activates nothing; only release held controls.
                            app.button.down = false;
                            app.preset.button.down = false;
                            app.filter.action.down = false;
                            app.pressed_modal = null;
                        }
                    }
                    if (app.opacity.dragging) {
                        app.opacity.dragging = false;
                        _ = s.SDL_CaptureMouse(false);
                    }
                    app.button.down = false;
                    app.filter.action.down = false;
                    app.preset.button.down = false;
                },
                else => {},
            }
        }
    }
}

fn sdlError() error{SDL} {
    std.log.err("{s}", .{s.SDL_GetError()});
    return error.SDL;
}

test "the dock specimen moves panels by their titles and by keyboard" {
    var app = App{ .alignment = .{ .name = "Alignment", .items = &.{} } };
    for (kinds, 0..) |kind, i| if (kind == .dock) {
        app.page = i;
        break;
    };
    var buffer: [64]u8 = undefined;
    // Drag the timeline's title onto the viewer's left side.
    const timeline = app.dockTitle(2);
    try std.testing.expect(app.dockPress(timeline.x + 20, timeline.y + 10));
    const viewer = app.dock.layout(app.specimen())[1];
    app.pointer_x = viewer.x + 12;
    app.pointer_y = viewer.y + @divTrunc(viewer.h, 2);
    try std.testing.expect(app.dockPointer());
    try std.testing.expectEqual(ui.Dock.Drop{ .target = 1, .side = .left }, app.dock_drop.?);
    app.dockRelease();
    try std.testing.expectEqualStrings("r0.340(0,r0.500(2,1))", try app.dock.format(&buffer));
    // Shift and an arrow docks the focused panel along that edge.
    app.focus = .specimen;
    app.dock_focus = 0;
    app.key(s.SDLK_DOWN, true);
    try std.testing.expectEqualStrings("c0.750(r0.500(2,1),0)", try app.dock.format(&buffer));
    app.key(s.SDLK_RIGHT, false);
    try std.testing.expectEqual(@as(ui.Dock.Panel, 1), app.dock_focus);
}

test "the icon search matches Lucide names, with spaces for dashes" {
    var app = App{ .alignment = .{ .name = "Alignment", .items = &.{} } };
    for (kinds, 0..) |kind, i| if (kind == .icon) {
        app.page = i;
        break;
    };
    app.refreshIcons();
    try std.testing.expectEqual(ui.Icon.lucide.all.len, app.icon_grid.count);
    app.icon_query = try ui.Input(256).init("Arrow Left");
    try std.testing.expect(app.iconMatches("arrow-left") and app.iconMatches("circle-arrow-left") and !app.iconMatches("arrow-right"));
    // The matches are rebuilt once per change to the search, not per frame.
    app.refreshIcons();
    const matched = app.icon_grid.count;
    try std.testing.expect(matched > 0 and matched < 100);
    for (app.iconMatchList()) |i| try std.testing.expect(app.iconMatches(ui.Icon.lucide.all[i].name));
    // The first cell holds the first match.
    const grid = app.iconGrid();
    const first = app.icon_grid.itemRect(grid, 0);
    try std.testing.expectEqual(@as(?usize, app.iconMatchList()[0]), app.iconAt(first.x + 4, first.y + 4));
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

/// A loudness curve beside the card's details: an anti-aliased line over a
/// faint area, with fades and sharp peaks that show how joins look.
fn drawLevels(c: Canvas, r: ui.Rect, theme: ui.Theme) void {
    if (r.h < 16 or r.w < 32) return;
    const shape = [_]f32{ 0.1, 0.1, 0.7, 0.45, 0.9, 0.2, 0.9, 0.2, 0.85, 0.6, 0.6, 0.05 };
    var points: [shape.len][2]f32 = undefined;
    const x0: f32 = @floatFromInt(r.x);
    const width: f32 = @floatFromInt(r.w);
    const bottom: f32 = @floatFromInt(r.y + r.h);
    const height: f32 = @floatFromInt(r.h - 4);
    for (shape, 0..) |level, i| {
        const fraction = @as(f32, @floatFromInt(i)) / @as(f32, shape.len - 1);
        points[i] = .{ x0 + fraction * width, bottom - level * height };
    }
    var faint = c;
    faint.opacity *= 0.2;
    faint.fillUnder(&points, bottom, theme.muted);
    c.polyline(&points, 1.5, theme.ink);
    // A dot on every point, drawn together.
    c.dots(&points, 3.5, 1, theme.panel, theme.ink);
}
