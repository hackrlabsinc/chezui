const std = @import("std");

pub const Rect = struct {
    x: i32,
    y: i32,
    w: i32,
    h: i32,

    pub fn contains(r: Rect, x: i32, y: i32) bool {
        return x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h;
    }

    /// The rectangle grown by `by` on every side.
    pub fn outset(r: Rect, by: i32) Rect {
        return .{ .x = r.x - by, .y = r.y - by, .w = r.w + 2 * by, .h = r.h + 2 * by };
    }

    /// The rectangle grown by `focus_outset`, so a clip around controls keeps
    /// their focus rings whole.
    pub fn withFocusRoom(r: Rect) Rect {
        return r.outset(focus_outset);
    }
};

/// How far focus rings reach outside their control. Clip regions holding
/// controls must reach this far past them, or the rings are cut off.
pub const focus_outset = 4;

test "focus rings fit in the room clips leave for them" {
    const r = Rect{ .x = 10, .y = 20, .w = 100, .h = 40 };
    try std.testing.expectEqual(Rect{ .x = 6, .y = 16, .w = 108, .h = 48 }, r.withFocusRoom());
}

pub const Theme = struct {
    background: u24,
    panel: u24,
    raised: u24,
    ink: u24,
    accent: u24,
    on_accent: u24 = 0xffffff,
    muted: u24 = 0xadadae,
    error_ink: u24 = 0xf6a39b,
    destructive: u24 = 0xa33d36,
    shadow_color: u24 = 0x000000,
    shadow_opacity: f32 = 0.16,
    relief: bool = true,
    highlight: u24 = 0xffffff,
    /// Keyboard focus indicators: visible, but quieter than the primary color.
    ring: u24 = 0x737373,

    /// Coss's neutral palette: the primary color is the foreground itself, and
    /// color is reserved for meaning, such as destructive actions and errors.
    pub const dark: Theme = .{ .background = 0x161616, .panel = 0x1f1f1f, .raised = 0x2e2e2e, .ink = 0xf2f2f2, .accent = 0xf2f2f2, .on_accent = 0x161616, .muted = 0x9a9a9a, .destructive = 0xe5484d };
    pub const light: Theme = .{ .background = 0xf4f4f4, .panel = 0xffffff, .raised = 0xebebeb, .ink = 0x1a1a1a, .accent = 0x1a1a1a, .on_accent = 0xfafafa, .muted = 0x6b6b6b, .ring = 0xa1a1a1, .shadow_opacity = 0.09, .error_ink = 0xc62a2f, .destructive = 0xdc3035 };
};

/// A raised face lit from above. Flat themes retain identical layout and hit areas.
pub fn raisedFace(c: anytype, r: Rect, radius: i32, face: u24, t: Theme, blur: f32) void {
    if (!t.relief) {
        c.rounded(r, radius, face);
        return;
    }
    c.shadow(r, radius, blur, if (blur > 2) 3 else 1, t);
    c.rounded(r, radius, blend(face, t.shadow_color, 0.22));
    c.rounded(.{ .x = r.x, .y = r.y, .w = r.w, .h = r.h - 1 }, radius, blend(face, t.highlight, 0.18));
    c.gloss(.{ .x = r.x + 1, .y = r.y + 1, .w = r.w - 2, .h = r.h - 3 }, @max(1, radius - 1), face, 0.035, false);
}

/// The face of a physical knob or thumb: near-white in both themes.
pub fn knobFace(t: Theme) u24 {
    return blend(t.highlight, t.panel, 0.12);
}

/// A well pressed into the surface: shaded at the top, with a lit bottom lip.
/// Flat themes retain identical layout and hit areas.
pub fn recessed(c: anytype, r: Rect, radius: i32, face: u24, t: Theme) void {
    if (!t.relief) {
        c.rounded(r, radius, face);
        return;
    }
    c.rounded(r, radius, blend(face, t.highlight, 0.05));
    c.rounded(.{ .x = r.x, .y = r.y, .w = r.w, .h = r.h - 1 }, radius, blend(face, t.shadow_color, 0.16));
    c.gloss(.{ .x = r.x + 1, .y = r.y + 1, .w = r.w - 2, .h = r.h - 2 }, @max(1, radius - 1), face, 0.05, true);
}

pub fn blend(base: u24, target: u24, amount: f32) u24 {
    var rgb: u24 = 0;
    inline for (.{ 0, 8, 16 }) |shift| {
        const a: f32 = @floatFromInt((base >> shift) & 255);
        const b: f32 = @floatFromInt((target >> shift) & 255);
        rgb |= @as(u24, @intFromFloat(@round(a + (b - a) * std.math.clamp(amount, 0, 1)))) << shift;
    }
    return rgb;
}

pub const Component = enum {
    segmented_control,
    switch_control,
    checkbox,
    progress,
    badge,
    button,
    toggle,
    toggle_group,
    radio_group,
    checkbox_group,
    slider,
    color_wheel,
    curve_editor,
    meter,
    accordion,
    collapsible,
    tabs,
    input,
    label,
    textarea,
    number_field,
    input_group,
    field,
    fieldset,
    form,
    select,
    combobox,
    autocomplete,
    dialog,
    alert_dialog,
    sheet,
    drawer,
    otp_field,
    calendar,
    date_picker,
    menu,
    context_menu,
    command,
    scroll_area,
    sidebar,
    dock,
    table,
    kbd,
    icon,
    avatar,
    separator,
    toolbar,
    breadcrumb,
    pagination,
    list_box,
    property_list,
    card,
    frame,
    empty,
    group,
    spinner,
    toast,
    tooltip,
    popover,
    preview_card,
    skeleton,
    alert,

    pub fn title(kind: Component) [:0]const u8 {
        return switch (kind) {
            .segmented_control => "Segmented control",
            .switch_control => "Switch",
            .button => "Button",
            .toggle => "Toggle",
            .toggle_group => "Toggle group",
            .radio_group => "Radio group",
            .checkbox_group => "Checkbox group",
            .slider => "Slider",
            .color_wheel => "Color wheel",
            .curve_editor => "Curve editor",
            .meter => "Meter",
            .accordion => "Accordion",
            .collapsible => "Collapsible",
            .tabs => "Tabs",
            .input => "Input",
            .label => "Label",
            .textarea => "Textarea",
            .number_field => "Number field",
            .input_group => "Input group",
            .field => "Field",
            .fieldset => "Fieldset",
            .form => "Form",
            .select => "Select",
            .combobox => "Combobox",
            .autocomplete => "Autocomplete",
            .dialog => "Dialog",
            .alert_dialog => "Alert dialog",
            .sheet => "Sheet",
            .drawer => "Drawer",
            .otp_field => "OTP field",
            .calendar => "Calendar",
            .date_picker => "Date picker",
            .menu => "Menu",
            .context_menu => "Context menu",
            .command => "Command",
            .scroll_area => "Scroll area",
            .sidebar => "Sidebar",
            .dock => "Dock",
            .table => "Table",
            .kbd => "Kbd",
            .icon => "Icon",
            .avatar => "Avatar",
            .separator => "Separator",
            .toolbar => "Toolbar",
            .breadcrumb => "Breadcrumb",
            .pagination => "Pagination",
            .alert => "Alert",
            .list_box => "List box",
            .property_list => "Property list",
            .card => "Card",
            .frame => "Frame",
            .empty => "Empty",
            .group => "Group",
            .spinner => "Spinner",
            .toast => "Toast",
            .tooltip => "Tooltip",
            .popover => "Popover",
            .preview_card => "Preview card",
            .skeleton => "Skeleton",
            .checkbox => "Checkbox",
            .progress => "Progress",
            .badge => "Badge",
        };
    }
};

pub const SegmentedControl = struct {
    labels: []const [:0]const u8,
    selected: usize = 0,
    /// Indicator position in segments; slides like Coss's tab indicator.
    indicator: Transition = .{},
    primed: bool = false,

    fn segment(self: SegmentedControl, r: Rect, i: usize) Rect {
        const n: i32 = @intCast(self.labels.len);
        const left = @divFloor(r.w * @as(i32, @intCast(i)), n);
        const right = @divFloor(r.w * @as(i32, @intCast(i + 1)), n);
        return .{ .x = r.x + left, .y = r.y, .w = right - left, .h = r.h };
    }

    /// Segments are a radio group: the selected segment is checked, and arrow keys move it.
    pub fn child(self: SegmentedControl, i: usize, focused: bool) AccessibleNode {
        return .{ .name = self.labels[i], .role = .radio, .pressed = i == self.selected, .disabled = false, .focused = focused and i == self.selected };
    }

    pub fn hit(self: SegmentedControl, r: Rect, x: i32, y: i32) ?usize {
        for (self.labels, 0..) |_, i| if (self.segment(r, i).contains(x, y)) return i;
        return null;
    }

    pub fn click(self: *SegmentedControl, r: Rect, x: i32, y: i32) void {
        for (self.labels, 0..) |_, i| {
            if (self.segment(r, i).contains(x, y)) self.selected = i;
        }
    }

    pub fn move(self: *SegmentedControl, forward: bool) void {
        if (self.labels.len == 0) return;
        const delta = if (forward) 1 else self.labels.len - 1;
        self.selected = (self.selected + delta) % self.labels.len;
    }

    /// The first call places the indicator without animating.
    pub fn advance(self: *SegmentedControl, dt: u64, reduced: bool) bool {
        const target: f32 = @floatFromInt(self.selected);
        if (!self.primed) {
            self.primed = true;
            self.indicator.set(target);
            return false;
        }
        return self.indicator.advance(target, dt, duration.tabs, reduced);
    }

    pub fn draw(self: SegmentedControl, canvas: anytype, r: Rect, theme: Theme) void {
        if (self.labels.len == 0) return;
        canvas.rounded(r, 9, blend(theme.panel, theme.raised, 0.7));
        const position = if (self.primed) self.indicator.value else @as(f32, @floatFromInt(self.selected));
        const lo: usize = @intFromFloat(@floor(position));
        const hi = @min(lo + 1, self.labels.len - 1);
        const f = position - @as(f32, @floatFromInt(lo));
        const a = self.segment(r, lo);
        const b = self.segment(r, hi);
        const x = @as(f32, @floatFromInt(a.x)) + @as(f32, @floatFromInt(b.x - a.x)) * f;
        const w = @as(f32, @floatFromInt(a.w)) + @as(f32, @floatFromInt(b.w - a.w)) * f;
        const pill = Rect{ .x = @as(i32, @intFromFloat(@round(x))) + 3, .y = r.y + 3, .w = @as(i32, @intFromFloat(@round(w))) - 6, .h = r.h - 6 };
        const chip = if (theme.panel > 0x808080) theme.panel else blend(theme.raised, theme.ink, 0.1);
        for (self.labels, 0..) |label, i| canvas.center(self.segment(r, i), label, theme.muted);
        raisedFace(canvas, pill, 7, chip, theme, 1.5);
        // Labels switch color exactly where the sliding pill covers them.
        const lit = canvas.clipTo(pill);
        defer lit.unclip(canvas);
        for (self.labels, 0..) |label, i| lit.center(self.segment(r, i), label, theme.ink);
    }
};

pub const Switch = struct {
    checked: bool = false,
    /// Held by a pointer or key; the thumb stretches toward its travel direction.
    pressed: bool = false,
    position: Transition = .{},
    track: Transition = .{},
    stretch: Transition = .{},
    stretch_wait: u64 = 0,
    pub fn advance(self: *Switch, dt: u64, reduced: bool) bool {
        const target: f32 = if (self.checked) 1 else 0;
        var moving = self.position.advance(target, dt, duration.switch_thumb, reduced);
        moving = self.track.advance(target, dt, 200, reduced) or moving;
        // Coss delays the press stretch by 100 ms, then scales over 100 ms.
        const want: f32 = if (self.pressed) 1 else 0;
        if (want != self.stretch.target and !reduced) {
            if (self.stretch_wait < 100) {
                self.stretch_wait += dt;
                return true;
            }
        }
        self.stretch_wait = 0;
        return self.stretch.advance(want, dt, 100, reduced) or moving;
    }

    pub fn press(self: *Switch, down: bool) void {
        self.pressed = down;
        self.stretch_wait = 0;
    }

    pub fn activate(self: *Switch) void {
        self.checked = !self.checked;
    }

    pub fn draw(self: Switch, canvas: anytype, r: Rect, theme: Theme) void {
        recessed(canvas, r, @divFloor(r.h, 2), blend(blend(theme.panel, theme.ink, 0.16), theme.accent, self.track.value), theme);
        const offset: i32 = @intFromFloat(@round(self.position.value * @as(f32, @floatFromInt(r.w - r.h))));
        const size = r.h - 6;
        const extra: i32 = @intFromFloat(@round(@as(f32, @floatFromInt(size)) * 0.1 * self.stretch.value));
        // Unchecked thumbs grow from their left edge, checked thumbs from their right.
        const grow_left: i32 = if (self.checked) extra else 0;
        const thumb = Rect{ .x = r.x + offset + 3 - grow_left, .y = r.y + 3, .w = size + extra, .h = size };
        raisedFace(canvas, thumb, @divFloor(thumb.h, 2), theme.on_accent, theme, 1.6);
    }
};

pub const Button = @import("actions.zig").Button;
pub const NumberField = @import("number_field.zig").NumberField;
test {
    _ = @import("number_field.zig");
}
pub const Input = @import("input.zig").Input;
pub const InputGroup = @import("input_group.zig").InputGroup;
pub const Field = @import("field.zig").Field;
pub const Fieldset = @import("fieldset.zig").Fieldset;
pub const Form = @import("form.zig").Form;
pub const Select = @import("select.zig").Select;
test {
    _ = @import("select.zig");
}
pub const Combobox = @import("combobox.zig").Combobox;
pub const Autocomplete = @import("autocomplete.zig").Autocomplete;
pub const Dialog = @import("dialog.zig").Dialog;
pub const AlertDialog = @import("alert_dialog.zig").AlertDialog;
pub const Sheet = @import("sheet.zig").Sheet;
test {
    _ = @import("field.zig");
}
pub const Textarea = @import("input.zig").Textarea;
pub const Label = @import("input.zig").Label;
test {
    _ = @import("input.zig");
}
pub const Tabs = @import("tabs.zig").Tabs;
pub const Tab = @import("tabs.zig").Tab;
test {
    _ = @import("tabs.zig");
}
pub const Accordion = @import("disclosure.zig").Accordion;
pub const Collapsible = @import("disclosure.zig").Collapsible;
pub const Transition = @import("motion.zig").Transition;
pub const Ease = @import("motion.zig").Ease;
pub const Presence = @import("motion.zig").Presence;
pub const duration = @import("motion.zig").duration;
test {
    _ = @import("motion.zig");
}
pub const Range = @import("range.zig").Range;
pub const Slider = @import("range.zig").Slider;
pub const ColorWheel = @import("color_wheel.zig").ColorWheel;
pub const Curve = @import("curve.zig").Curve;
pub const CurveEditor = @import("curve.zig").CurveEditor;
test {
    _ = @import("curve.zig");
}
test {
    _ = @import("color_wheel.zig");
}
pub const Meter = @import("range.zig").Meter;
pub const ProgressRing = @import("range.zig").ProgressRing;
pub const RadioGroup = @import("choices.zig").RadioGroup;
pub const CheckboxGroup = @import("choices.zig").CheckboxGroup;
pub const ChoiceOption = @import("choices.zig").Option;
pub const Toggle = @import("actions.zig").Toggle;
pub const ToggleGroup = @import("actions.zig").ToggleGroup;
pub const AccessibleNode = @import("actions.zig").AccessibleNode;
test {
    _ = @import("actions.zig");
}

pub const Checkbox = struct {
    checked: bool = false,
    appearance: enum { solid, ghost, raised } = .raised,
    stroke: Transition = .{},
    pub fn advance(self: *Checkbox, dt: u64, reduced: bool) bool {
        return self.stroke.advance(if (self.checked) 1 else 0, dt, 185, reduced);
    }

    pub fn activate(self: *Checkbox) void {
        self.checked = !self.checked;
    }

    pub fn draw(self: Checkbox, canvas: anytype, r: Rect, theme: Theme) void {
        const p = self.stroke.value;
        const face = blend(theme.raised, theme.accent, p);
        const inner = Rect{ .x = r.x + 1, .y = r.y + 1, .w = r.w - 2, .h = r.h - 2 };
        switch (self.appearance) {
            .solid => canvas.rounded(r, 5, face),
            .ghost => {
                canvas.rounded(r, 5, blend(theme.muted, theme.accent, p));
                canvas.rounded(inner, 4, theme.panel);
            },
            .raised => {
                raisedFace(canvas, r, 5, face, theme, 2);
            },
        }
        if (p > 0) canvas.checkmark(r, p, if (self.appearance == .ghost) theme.accent else theme.on_accent);
    }
};

pub const Badge = struct {
    label: [:0]const u8,
    pub fn draw(self: Badge, canvas: anytype, r: Rect, theme: Theme) void {
        canvas.pill(r, theme.raised);
        canvas.center(r, self.label, theme.ink);
    }
};

pub const Progress = struct {
    fraction: f32,
    pub fn draw(self: Progress, canvas: anytype, r: Rect, theme: Theme) void {
        recessed(canvas, r, @divTrunc(r.h, 2), blend(theme.panel, theme.ink, 0.1), theme);
        const width: i32 = @intFromFloat(@round(@as(f32, @floatFromInt(r.w)) * std.math.clamp(self.fraction, 0, 1)));
        if (width > 1) canvas.gloss(.{ .x = r.x, .y = r.y, .w = width, .h = r.h }, @divTrunc(@min(r.h, width), 2), theme.accent, 0.05, false);
    }
};

test "segment boundaries follow rendered widths and ignore outside clicks" {
    var control: SegmentedControl = .{ .labels = &.{ "A", "B", "C" } };
    const r: Rect = .{ .x = 10, .y = 5, .w = 100, .h = 24 };
    control.click(r, 76, 5);
    try std.testing.expectEqual(2, control.selected);
    control.click(r, 11, 29);
    try std.testing.expectEqual(2, control.selected);
    control.move(true);
    try std.testing.expectEqual(0, control.selected);
    control.move(false);
    try std.testing.expectEqual(2, control.selected);
}

pub const CursorShape = @import("cursor.zig").CursorShape;
pub const CursorPart = @import("cursor.zig").Part;

pub const Icon = @import("icon.zig").Icon;
/// Geometry for anti-aliased lines.
pub const stroke = @import("stroke.zig");
test {
    _ = stroke;
}

test {
    _ = @import("cursor.zig");
    _ = @import("icon.zig");
}

pub const Kbd = @import("display.zig").Kbd;
pub const Avatar = @import("display.zig").Avatar;
pub const Separator = @import("display.zig").Separator;
pub const Alert = @import("display.zig").Alert;

pub const Card = @import("containers.zig").Card;
pub const Frame = @import("containers.zig").Frame;
pub const Empty = @import("containers.zig").Empty;
pub const Group = @import("containers.zig").Group;
pub const Spinner = @import("loading.zig").Spinner;
pub const Skeleton = @import("loading.zig").Skeleton;

pub const Toolbar = @import("navigation.zig").Toolbar;
pub const Breadcrumb = @import("navigation.zig").Breadcrumb;
pub const Pagination = @import("navigation.zig").Pagination;

pub const Drawer = @import("drawer.zig").Drawer;
pub const OtpField = @import("otp.zig").OtpField;

pub const Popover = @import("floating.zig").Popover;
pub const ListBox = @import("list_box.zig").ListBox;
pub const VirtualList = @import("virtual_list.zig").VirtualList;
pub const Scrollbar = @import("scrollbar.zig").Scrollbar;
test {
    _ = @import("scrollbar.zig");
}
pub const Dock = @import("dock.zig").Dock;

test {
    _ = @import("virtual_list.zig");
    _ = @import("dock.zig");
}
pub const PropertyList = @import("list_box.zig").PropertyList;
pub const fitText = @import("list_box.zig").fitText;
test {
    _ = @import("list_box.zig");
}
pub const HoverIntent = @import("floating.zig").HoverIntent;
test {
    _ = @import("floating.zig");
}
pub const PreviewCard = @import("floating.zig").PreviewCard;
pub const Tooltip = @import("floating.zig").Tooltip;
pub const Toast = @import("floating.zig").Toast;

pub const Calendar = @import("calendar.zig").Calendar;
pub const Date = @import("calendar.zig").Date;
test {
    _ = @import("calendar.zig");
}
pub const DatePicker = @import("calendar.zig").DatePicker;

pub const Menu = @import("menu.zig").Menu;
pub const ContextMenu = @import("menu.zig").ContextMenu;
test {
    _ = @import("menu.zig");
}

pub const ScrollArea = @import("data_views.zig").ScrollArea;
pub const Sidebar = @import("data_views.zig").Sidebar;
pub const Table = @import("data_views.zig").Table;

pub const Command = @import("command.zig").Command;

test "calendar crosses leap day and selects inclusive reverse ranges" {
    var calendar = Calendar{ .mode = .range, .cursor = .{ .year = 2024, .month = 3, .day = 1 } };
    calendar.select();
    calendar.cursor.shift(-2);
    calendar.select();
    try std.testing.expect(calendar.contains(.{ .year = 2024, .month = 2, .day = 29 }));
    try std.testing.expect(!calendar.contains(.{ .year = 2024, .month = 3, .day = 2 }));
    var dates: [2]@import("calendar.zig").Date = undefined;
    calendar.mode = .multiple;
    calendar.dates = &dates;
    calendar.select();
    calendar.cursor.shift(1);
    calendar.select();
    try std.testing.expectEqual(2, calendar.count);
    calendar.select();
    try std.testing.expectEqual(1, calendar.count);
}

test "drawer swipe snaps and dismisses a nested drawer before its parent" {
    var root = Drawer.init("Tracks");
    var child = Drawer.init("Settings");
    root.dialog.open(1);
    try std.testing.expect(root.openChild(&child));
    child.begin(200);
    child.move(140);
    child.release();
    try std.testing.expect(child.expanded and root.top() == &child);
    for (0..2) |_| {
        while (child.advance(16, false)) {}
        child.begin(140);
        child.move(220);
        child.release();
    }
    try std.testing.expect(root.top() == &root and root.dialog.opened and root.dialog.focus == 1);
}
pub const WindowControls = @import("window_controls.zig").WindowControls;
test {
    _ = @import("window_controls.zig");
}
