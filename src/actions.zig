const std = @import("std");
const ui = @import("root.zig");

pub const AccessibleNode = struct {
    name: [:0]const u8,
    role: enum { button, toggle_button, group, radio, checkbox, slider, meter, tab_list, tab, tab_panel, label, entry, spin_button, form, select, list_box, option, combobox, dialog, alert_dialog, image, separator, notification, toolbar, link, tooltip, menu, menu_item, table, table_row, column_header, table_cell, scroll_area, check_menu_item },
    selected: ?bool = null,
    range: ?ui.Range = null,
    increment: f64 = 0,
    disabled: bool,
    required: bool = false,
    invalid: bool = false,
    focused: bool,
    pressed: ?bool = null,
    expanded: ?bool = null,
};

pub const Button = struct {
    label: [:0]const u8,
    disabled: bool = false,
    down: bool = false,
    /// A raised neutral face instead of the accent color.
    secondary: bool = false,
    /// Keys drawn as caps before the label.
    shortcut: ?ui.Kbd = null,
    /// An icon drawn just before the label.
    icon: ?ui.Icon = null,
    /// Draws the icon alone. The label still names the button for screen readers.
    label_hidden: bool = false,
    /// A quiet button in muted ink that brightens under the pointer, for
    /// actions that shouldn't draw the eye.
    subdued: bool = false,

    pub fn begin(self: *Button) void {
        self.down = !self.disabled;
    }

    pub fn release(self: *Button) bool {
        const activate = self.down and !self.disabled;
        self.down = false;
        return activate;
    }

    pub fn node(self: Button, focused: bool) AccessibleNode {
        return .{ .name = self.label, .role = .button, .disabled = self.disabled, .focused = focused and !self.disabled };
    }

    pub fn draw(self: Button, c: anytype, r: ui.Rect, theme: ui.Theme, focused: bool) void {
        paint(c, r, theme, if (self.label_hidden and self.icon != null) "" else self.label, .{ .shortcut = self.shortcut, .icon = self.icon }, self.disabled, self.down, focused, if (self.secondary) .secondary else .primary);
    }
    /// A flat button whose background shows under the pointer, by `hover` from 0 to 1.
    pub fn drawQuiet(self: Button, c: anytype, r: ui.Rect, t: ui.Theme, hover: f32) void {
        if (!self.disabled and hover > 0) c.rounded(r, 6, ui.blend(t.background, t.raised, hover * 0.75));
        const ink = if (self.disabled) t.muted else if (self.subdued) ui.blend(t.muted, t.ink, hover) else t.ink;
        content(c, r, if (self.label_hidden and self.icon != null) "" else self.label, .{ .icon = self.icon }, t.raised, ink);
    }
};

const Look = enum { primary, secondary, toggle };

fn paint(c: anytype, r: ui.Rect, t: ui.Theme, label: [:0]const u8, extras: Extras, disabled: bool, pressed: bool, focused: bool, look: Look) void {
    if (focused and !disabled) {
        c.rounded(.{ .x = r.x - 4, .y = r.y - 4, .w = r.w + 8, .h = r.h + 8 }, 12, t.ring);
        c.rounded(.{ .x = r.x - 2, .y = r.y - 2, .w = r.w + 4, .h = r.h + 4 }, 10, t.panel);
    }
    const accent = !disabled and switch (look) {
        .primary => !pressed,
        .secondary => false,
        .toggle => pressed,
    };
    const face = if (disabled) t.panel else if (accent) t.accent else if (look == .secondary and pressed) t.panel else t.raised;
    if (pressed or disabled) c.rounded(r, 8, face) else ui.raisedFace(c, r, 8, face, t, 2);
    if (pressed and look == .toggle) c.rounded(.{ .x = r.x + @divTrunc(r.w - 14, 2), .y = r.y + r.h - 5, .w = 14, .h = 2 }, 1, if (disabled) t.muted else t.on_accent);
    const ink = if (disabled) t.muted else if (accent) t.on_accent else t.ink;
    content(c, r, label, extras, face, ink);
}

/// A button's caps, icon, and label, centered together in `r`.
fn content(c: anytype, r: ui.Rect, label: [:0]const u8, extras: Extras, face: u24, ink: u24) void {
    if (extras.shortcut == null and extras.icon == null) return c.center(r, label, ink);

    const keys_gap = 10;
    const icon_size = 16;
    const icon_gap = 6;
    const keys_width = if (extras.shortcut) |keys| keys.inlineWidth(c) + keys_gap else 0;
    // An icon without a label has no gap after it.
    const icon_width: i32 = if (extras.icon == null) 0 else if (label.len == 0) icon_size else icon_size + icon_gap;
    const label_width = c.measure(label);
    var x = r.x + @divTrunc(r.w - keys_width - icon_width - label_width, 2);
    const center_y = r.y + @divTrunc(r.h, 2);
    if (extras.shortcut) |keys| keys.drawInline(c, x, center_y, face, ink);
    x += keys_width;
    if (extras.icon) |glyph| c.icon(glyph, .{ .x = x, .y = center_y - icon_size / 2, .w = icon_size, .h = icon_size }, ink);
    x += icon_width;
    c.center(.{ .x = x, .y = r.y, .w = label_width, .h = r.h }, label, ink);
}

/// What a button can show beside its label.
const Extras = struct {
    shortcut: ?ui.Kbd = null,
    icon: ?ui.Icon = null,
};

pub const Toggle = struct {
    label: [:0]const u8,
    pressed: bool = false,
    disabled: bool = false,
    pub fn activate(self: *Toggle) void {
        if (!self.disabled) self.pressed = !self.pressed;
    }
    pub fn node(self: Toggle, focused: bool) AccessibleNode {
        return .{ .name = self.label, .role = .toggle_button, .pressed = self.pressed, .disabled = self.disabled, .focused = focused and !self.disabled };
    }
    pub fn draw(self: Toggle, c: anytype, r: ui.Rect, t: ui.Theme, focused: bool) void {
        paint(c, r, t, self.label, .{}, self.disabled, self.pressed, focused, .toggle);
    }
};

pub const ToggleGroup = struct {
    name: [:0]const u8,
    items: []Toggle,
    multiple: bool = false,
    disabled: bool = false,
    cursor: usize = 0,

    pub fn focusable(self: ToggleGroup) bool {
        if (self.disabled) return false;
        for (self.items) |item| if (!item.disabled) return true;
        return false;
    }
    pub fn move(self: *ToggleGroup, forward: bool) void {
        if (!self.focusable()) return;
        for (0..self.items.len) |_| {
            self.cursor = (self.cursor + (if (forward) @as(usize, 1) else self.items.len - 1)) % self.items.len;
            if (!self.items[self.cursor].disabled) return;
        }
    }
    pub fn activate(self: *ToggleGroup, index: usize) void {
        if (self.disabled or index >= self.items.len or self.items[index].disabled) return;
        self.cursor = index;
        const pressed = !self.items[index].pressed;
        if (!self.multiple) for (self.items) |*item| {
            item.pressed = false;
        };
        self.items[index].pressed = pressed;
    }
    pub fn node(self: ToggleGroup) AccessibleNode {
        return .{ .name = self.name, .role = .group, .disabled = self.disabled, .focused = false };
    }
    pub fn child(self: ToggleGroup, index: usize, focused: bool) AccessibleNode {
        var item = self.items[index];
        item.disabled = item.disabled or self.disabled;
        return item.node(focused and index == self.cursor);
    }
    fn cell(self: ToggleGroup, r: ui.Rect, index: usize) ui.Rect {
        const n: i32 = @intCast(self.items.len);
        const left = @divTrunc(r.w * @as(i32, @intCast(index)), n);
        const right = @divTrunc(r.w * @as(i32, @intCast(index + 1)), n);
        return .{ .x = r.x + left + 3, .y = r.y, .w = right - left - 6, .h = r.h };
    }
    pub fn hit(self: ToggleGroup, r: ui.Rect, x: i32, y: i32) ?usize {
        for (0..self.items.len) |i| if (self.cell(r, i).contains(x, y)) return i;
        return null;
    }
    pub fn click(self: *ToggleGroup, r: ui.Rect, x: i32, y: i32) void {
        for (0..self.items.len) |i| if (self.cell(r, i).contains(x, y)) self.activate(i);
    }
    pub fn draw(self: ToggleGroup, c: anytype, r: ui.Rect, t: ui.Theme, focused: bool) void {
        for (self.items, 0..) |item, i| {
            var control = item;
            control.disabled = control.disabled or self.disabled;
            control.draw(c, self.cell(r, i), t, focused and self.cursor == i);
        }
    }
};

test "actions expose state and prevent disabled activation" {
    var b = Button{ .label = "Export" };
    b.begin();
    try std.testing.expect(b.release());
    try std.testing.expect(!b.release());
    b.begin();
    b.disabled = true;
    try std.testing.expect(!b.release());
    try std.testing.expect(!b.node(true).focused);
    var items = [_]Toggle{ .{ .label = "Left" }, .{ .label = "Center", .disabled = true }, .{ .label = "Right" } };
    var group = ToggleGroup{ .name = "Alignment", .items = &items };
    group.activate(0);
    group.move(true);
    try std.testing.expectEqual(@as(usize, 2), group.cursor);
    group.activate(group.cursor);
    try std.testing.expect(!items[0].pressed and items[2].pressed);
    group.multiple = true;
    group.activate(0);
    try std.testing.expect(items[2].pressed);
    group.disabled = true;
    group.activate(2);
    try std.testing.expect(group.child(2, true).disabled and !group.child(2, true).focused and group.child(2, true).pressed.?);
}
