const ui = @import("root.zig");

pub const Collapsible = struct {
    label: [:0]const u8,
    expanded: bool = false,
    disabled: bool = false,
    content_height: i32 = 52,
    reveal: ui.Transition = .{},
    pub fn advance(self: *Collapsible, dt: u64, reduced: bool) bool {
        return self.reveal.advance(if (self.expanded) 1 else 0, dt, ui.duration.disclosure, reduced);
    }
    pub fn visibleHeight(self: Collapsible) i32 {
        return @intFromFloat(@round(@as(f32, @floatFromInt(self.content_height)) * self.reveal.value));
    }

    pub fn toggle(self: *Collapsible) void {
        if (!self.disabled) self.expanded = !self.expanded;
    }
    pub fn height(self: Collapsible) i32 {
        return 44 + self.visibleHeight();
    }
    pub fn body(self: Collapsible, header: ui.Rect) ?ui.Rect {
        if (!self.expanded) return null;
        return .{ .x = header.x, .y = header.y + header.h, .w = header.w, .h = self.content_height };
    }
    pub fn node(self: Collapsible, focused: bool) ui.AccessibleNode {
        return .{ .name = self.label, .role = .button, .expanded = self.expanded, .disabled = self.disabled, .focused = focused and !self.disabled };
    }
    pub fn draw(self: Collapsible, c: anytype, r: ui.Rect, t: ui.Theme, focused: bool, hover: f32) void {
        if (focused) c.rounded(r, 8, t.accent);
        const inset: i32 = if (focused) 2 else 0;
        c.rounded(.{ .x = r.x + inset, .y = r.y + inset, .w = r.w - 2 * inset, .h = r.h - 2 * inset }, 8 - inset, ui.blend(t.panel, t.raised, 0.28 + hover * 0.45));
        c.text(r.x + 14, r.y + 12, self.label, if (self.disabled) t.muted else t.ink);
        const cx = r.x + r.w - 26;
        const cy = r.y + @divTrunc(r.h, 2);
        c.pill(.{ .x = cx - 6, .y = cy - 1, .w = 12, .h = 2 }, t.muted);
        const stroke: i32 = @intFromFloat(@round(6 * (1 - self.reveal.value)));
        if (stroke > 0) c.pill(.{ .x = cx - 1, .y = cy - stroke, .w = 2, .h = 2 * stroke }, t.muted);
    }
};

pub const Accordion = struct {
    sections: []Collapsible,
    multiple: bool = false,
    cursor: usize = 0,

    pub fn activate(self: *Accordion, i: usize) void {
        if (i >= self.sections.len or self.sections[i].disabled) return;
        const open = !self.sections[i].expanded;
        if (open and !self.multiple) for (self.sections) |*section| {
            section.expanded = false;
        };
        self.sections[i].expanded = open;
        self.cursor = i;
    }
    pub fn move(self: *Accordion, forward: bool) void {
        const n = self.sections.len;
        for (0..n) |_| {
            self.cursor = (self.cursor + (if (forward) @as(usize, 1) else n - 1)) % n;
            if (!self.sections[self.cursor].disabled) return;
        }
    }
    pub fn header(self: Accordion, r: ui.Rect, i: usize) ui.Rect {
        var y = r.y;
        for (self.sections[0..i]) |section| y += section.height() + 4;
        return .{ .x = r.x, .y = y, .w = r.w, .h = 44 };
    }
    pub fn height(self: Accordion) i32 {
        var h: i32 = 0;
        for (self.sections) |section| h += section.height() + 4;
        return @max(0, h - 4);
    }
};
