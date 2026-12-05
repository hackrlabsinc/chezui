//! Panels that tile an area as a tree of splits. People resize them by dragging
//! the gaps between them, and rearrange them by dragging one onto another: onto
//! a side of a panel to split it, onto its middle to swap the two, or onto an
//! edge of the whole dock to run along that edge. Layouts save as short text.
const std = @import("std");
const ui = @import("root.zig");
const Rect = ui.Rect;

pub const Dock = struct {
    pub const max_panels = 8;
    pub const Panel = u8;

    /// `row` places its two parts side by side; `column` stacks them.
    pub const Axis = enum { row, column };
    pub const Side = enum { left, right, top, bottom, center };

    /// Where a dragged panel would land: beside, or in place of, `target`, or along
    /// an edge of the whole dock when `target` is null.
    pub const Drop = struct { target: ?Panel, side: Side };

    /// A split, identified by its node, whose gap can be dragged.
    pub const Divider = u8;

    const capacity = 2 * max_panels - 1;
    const Index = u8;
    const Split = struct { axis: Axis, ratio: f32, first: Index, second: Index };
    const Node = union(enum) { free, panel: Panel, split: Split };

    nodes: [capacity]Node = @splat(.free),
    root: Index = 0,
    gap: i32 = 8,
    /// Each panel's smallest width and height.
    min: [max_panels][2]i32 = @splat(.{ 0, 0 }),
    /// How far each panel's grip has slid in beside its title, from 0 to 1.
    grip: [max_panels]ui.Transition = @splat(.{}),
    /// The panel whose title the pointer is over.
    hovered: ?Panel = null,
    /// After a move, panels glide from where they were (`from`) to their new places.
    from: [max_panels]Rect = @splat(.{ .x = 0, .y = 0, .w = 0, .h = 0 }),
    travel: ui.Transition = .{ .value = 1, .from = 1, .target = 1 },

    /// How far from the dock's outer edge a drop runs along that edge.
    pub const edge_reach = 28;
    /// A grip's width, and how far a title moves right to make room for it.
    pub const grip_width = 18;
    pub const grip_ms = 160;
    pub const move_ms = 220;

    // --- Text form ---------------------------------------------------------------

    /// Reads a layout such as `c0.66(r0.22(0,1),2)`: a digit is a panel; `r` and
    /// `c` are row and column splits, with the share of the first part.
    pub fn parse(text: []const u8, panels: usize) error{InvalidLayout}!Dock {
        var dock = Dock{};
        var reader = Reader{ .text = text };
        dock.root = try dock.read(&reader);
        if (reader.i != text.len) return error.InvalidLayout;
        // Every panel appears exactly once.
        var seen: [max_panels]bool = @splat(false);
        for (dock.nodes) |node| if (node == .panel) {
            if (node.panel >= panels or seen[node.panel]) return error.InvalidLayout;
            seen[node.panel] = true;
        };
        for (seen[0..panels]) |present| if (!present) return error.InvalidLayout;
        return dock;
    }

    fn read(self: *Dock, reader: *Reader) error{InvalidLayout}!Index {
        const ch = reader.peek() orelse return error.InvalidLayout;
        if (std.ascii.isDigit(ch)) {
            reader.i += 1;
            return self.add(.{ .panel = ch - '0' });
        }
        if (ch != 'r' and ch != 'c') return error.InvalidLayout;
        reader.i += 1;
        const start = reader.i;
        while (reader.peek()) |d| : (reader.i += 1) if (d == '(') break;
        const ratio = std.fmt.parseFloat(f32, reader.text[start..reader.i]) catch return error.InvalidLayout;
        if (!(ratio > 0 and ratio < 1)) return error.InvalidLayout;
        try reader.expect('(');
        const first = try self.read(reader);
        try reader.expect(',');
        const second = try self.read(reader);
        try reader.expect(')');
        return self.add(.{ .split = .{ .axis = if (ch == 'r') .row else .column, .ratio = ratio, .first = first, .second = second } });
    }

    const Reader = struct {
        text: []const u8,
        i: usize = 0,
        fn peek(self: Reader) ?u8 {
            return if (self.i < self.text.len) self.text[self.i] else null;
        }
        fn expect(self: *Reader, ch: u8) error{InvalidLayout}!void {
            if (self.peek() != ch) return error.InvalidLayout;
            self.i += 1;
        }
    };

    /// The layout as text that `parse` reads back.
    pub fn format(self: *const Dock, buffer: []u8) error{NoSpaceLeft}![]const u8 {
        var writer = std.Io.Writer.fixed(buffer);
        self.write(&writer, self.root) catch return error.NoSpaceLeft;
        return writer.buffered();
    }

    fn write(self: *const Dock, writer: *std.Io.Writer, i: Index) !void {
        switch (self.nodes[i]) {
            .free => unreachable,
            .panel => |p| try writer.print("{d}", .{p}),
            .split => |s| {
                try writer.print("{c}{d:.3}(", .{ @as(u8, if (s.axis == .row) 'r' else 'c'), s.ratio });
                try self.write(writer, s.first);
                try writer.writeByte(',');
                try self.write(writer, s.second);
                try writer.writeByte(')');
            },
        }
    }

    fn add(self: *Dock, node: Node) error{InvalidLayout}!Index {
        for (&self.nodes, 0..) |*slot, i| if (slot.* == .free) {
            slot.* = node;
            return @intCast(i);
        };
        return error.InvalidLayout;
    }

    // --- Geometry ----------------------------------------------------------------

    /// The smallest size of node `i` along `axis` (0 for width, 1 for height).
    fn minimum(self: *const Dock, i: Index, dimension: u1) i32 {
        return switch (self.nodes[i]) {
            .free => 0,
            .panel => |p| self.min[p][dimension],
            .split => |s| blk: {
                const a = self.minimum(s.first, dimension);
                const b = self.minimum(s.second, dimension);
                const along = (s.axis == .row) == (dimension == 0);
                break :blk if (along) a + b + self.gap else @max(a, b);
            },
        };
    }

    /// The length of a split's first part, given its whole length.
    fn firstLength(self: *const Dock, s: Split, length: i32) i32 {
        const dimension: u1 = if (s.axis == .row) 0 else 1;
        const room = length - self.gap;
        const min_first = self.minimum(s.first, dimension);
        const min_second = self.minimum(s.second, dimension);
        // Too little room for both minimums: share it in proportion to them.
        if (min_first + min_second > room) {
            const total = @max(1, min_first + min_second);
            return @divTrunc(room * min_first, total);
        }
        const wanted: i32 = @intFromFloat(@round(@as(f32, @floatFromInt(room)) * s.ratio));
        return std.math.clamp(wanted, min_first, room - min_second);
    }

    /// Every node's rectangle inside `r`.
    pub fn rects(self: *const Dock, r: Rect) [capacity]Rect {
        var out: [capacity]Rect = @splat(.{ .x = 0, .y = 0, .w = 0, .h = 0 });
        self.place(self.root, r, &out);
        return out;
    }

    fn place(self: *const Dock, i: Index, r: Rect, out: *[capacity]Rect) void {
        out[i] = r;
        const s = switch (self.nodes[i]) {
            .split => |s| s,
            else => return,
        };
        if (s.axis == .row) {
            const w = self.firstLength(s, r.w);
            self.place(s.first, .{ .x = r.x, .y = r.y, .w = w, .h = r.h }, out);
            self.place(s.second, .{ .x = r.x + w + self.gap, .y = r.y, .w = r.w - w - self.gap, .h = r.h }, out);
        } else {
            const h = self.firstLength(s, r.h);
            self.place(s.first, .{ .x = r.x, .y = r.y, .w = r.w, .h = h }, out);
            self.place(s.second, .{ .x = r.x, .y = r.y + h + self.gap, .w = r.w, .h = r.h - h - self.gap }, out);
        }
    }

    /// Where each panel is drawn: its place in `layout`, or on its way there after a move.
    pub fn frames(self: *const Dock, r: Rect) [max_panels]Rect {
        var out = self.layout(r);
        const t = self.travel.value;
        if (t >= 1) return out;
        for (&out, self.from) |*to, from| {
            if (from.w == 0 or to.w == 0) continue;
            to.* = .{
                .x = mix(from.x, to.x, t),
                .y = mix(from.y, to.y, t),
                .w = mix(from.w, to.w, t),
                .h = mix(from.h, to.h, t),
            };
        }
        return out;
    }

    fn mix(a: i32, b: i32, t: f32) i32 {
        return a + @as(i32, @intFromFloat(@round(@as(f32, @floatFromInt(b - a)) * t)));
    }

    /// Each panel's rectangle inside `r`, by panel.
    pub fn layout(self: *const Dock, r: Rect) [max_panels]Rect {
        const all = self.rects(r);
        var out: [max_panels]Rect = @splat(.{ .x = 0, .y = 0, .w = 0, .h = 0 });
        for (self.nodes, 0..) |node, i| if (node == .panel) {
            out[node.panel] = all[i];
        };
        return out;
    }

    // --- Resizing ----------------------------------------------------------------

    pub fn axis(self: *const Dock, divider: Divider) Axis {
        return self.nodes[divider].split.axis;
    }

    /// The gap a divider occupies.
    pub fn dividerRect(self: *const Dock, all: [capacity]Rect, divider: Divider) Rect {
        const s = self.nodes[divider].split;
        const first = all[s.first];
        return if (s.axis == .row)
            .{ .x = first.x + first.w, .y = first.y, .w = self.gap, .h = first.h }
        else
            .{ .x = first.x, .y = first.y + first.h, .w = first.w, .h = self.gap };
    }

    /// The divider under (x, y), if any. Its grab area reaches a little into the panels.
    pub fn dividerAt(self: *const Dock, r: Rect, x: i32, y: i32) ?Divider {
        const all = self.rects(r);
        for (self.nodes, 0..) |node, i| if (node == .split) {
            var gap = self.dividerRect(all, @intCast(i));
            if (node.split.axis == .row) {
                gap.x -= 2;
                gap.w += 4;
            } else {
                gap.y -= 2;
                gap.h += 4;
            }
            if (gap.contains(x, y)) return @intCast(i);
        };
        return null;
    }

    /// Moves a divider so its gap is centered on the pointer, within the panels' minimums.
    pub fn resize(self: *Dock, r: Rect, divider: Divider, x: i32, y: i32) void {
        const whole = self.rects(r)[divider];
        const s = &self.nodes[divider].split;
        const row = s.axis == .row;
        const length = if (row) whole.w else whole.h;
        const room = length - self.gap;
        if (room <= 0) return;
        const pointer = (if (row) x - whole.x else y - whole.y) - @divTrunc(self.gap, 2);
        const dimension: u1 = if (row) 0 else 1;
        const first = std.math.clamp(pointer, self.minimum(s.first, dimension), @max(self.minimum(s.first, dimension), room - self.minimum(s.second, dimension)));
        s.ratio = std.math.clamp(@as(f32, @floatFromInt(first)) / @as(f32, @floatFromInt(room)), 0.01, 0.99);
    }

    // --- Docking -----------------------------------------------------------------

    /// Where `dragged` would land if dropped at (x, y).
    pub fn dropAt(self: *const Dock, r: Rect, dragged: Panel, x: i32, y: i32) ?Drop {
        if (!r.contains(x, y)) return null;
        const outer: ?Side = if (x < r.x + edge_reach) .left else if (x >= r.x + r.w - edge_reach) .right else if (y < r.y + edge_reach) .top else if (y >= r.y + r.h - edge_reach) .bottom else null;
        if (outer) |side| return .{ .target = null, .side = side };
        const panels = self.layout(r);
        for (self.nodes) |node| if (node == .panel) {
            const p = node.panel;
            const area = panels[p];
            if (p == dragged or !area.contains(x, y)) continue;
            const u = @as(f32, @floatFromInt(x - area.x)) / @as(f32, @floatFromInt(@max(1, area.w)));
            const v = @as(f32, @floatFromInt(y - area.y)) / @as(f32, @floatFromInt(@max(1, area.h)));
            if (u > 0.3 and u < 0.7 and v > 0.3 and v < 0.7) return .{ .target = p, .side = .center };
            const edges = [_]f32{ u, 1 - u, v, 1 - v };
            const sides = [_]Side{ .left, .right, .top, .bottom };
            var nearest: usize = 0;
            for (edges, 0..) |e, i| if (e < edges[nearest]) {
                nearest = i;
            };
            return .{ .target = p, .side = sides[nearest] };
        };
        return null;
    }

    /// The share of its new split a dropped panel takes.
    fn share(drop: Drop) f32 {
        return if (drop.target == null) 0.25 else 0.5;
    }

    /// The area a drop would give the dragged panel, for a preview.
    pub fn previewRect(self: *const Dock, r: Rect, drop: Drop) Rect {
        const area = if (drop.target) |p| self.layout(r)[p] else r;
        const s = share(drop);
        const w: i32 = @intFromFloat(@round(@as(f32, @floatFromInt(area.w)) * s));
        const h: i32 = @intFromFloat(@round(@as(f32, @floatFromInt(area.h)) * s));
        return switch (drop.side) {
            .center => area,
            .left => .{ .x = area.x, .y = area.y, .w = w, .h = area.h },
            .right => .{ .x = area.x + area.w - w, .y = area.y, .w = w, .h = area.h },
            .top => .{ .x = area.x, .y = area.y, .w = area.w, .h = h },
            .bottom => .{ .x = area.x, .y = area.y + area.h - h, .w = area.w, .h = h },
        };
    }

    fn leaf(self: *const Dock, panel: Panel) ?Index {
        for (self.nodes, 0..) |node, i| if (node == .panel and node.panel == panel) return @intCast(i);
        return null;
    }

    fn parent(self: *const Dock, child: Index) ?Index {
        for (self.nodes, 0..) |node, i| if (node == .split and (node.split.first == child or node.split.second == child)) return @intCast(i);
        return null;
    }

    /// Moves `dragged` to `drop`, inside the dock's area `r`. Panels then glide from
    /// where they're drawn now to their new places as `advance` runs.
    pub fn move(self: *Dock, r: Rect, dragged: Panel, drop: Drop) void {
        if (drop.target == dragged) return;
        self.from = self.frames(r);
        self.travel.set(0);
        self.rearrange(dragged, drop);
    }

    fn rearrange(self: *Dock, dragged: Panel, drop: Drop) void {
        const from = self.leaf(dragged) orelse return;
        if (drop.side == .center) {
            const to = self.leaf(drop.target orelse return) orelse return;
            self.nodes[from] = .{ .panel = drop.target.? };
            self.nodes[to] = .{ .panel = dragged };
            return;
        }
        // Take the panel out: its sibling takes its parent's place.
        const up = self.parent(from) orelse return;
        const s = self.nodes[up].split;
        const sibling = if (s.first == from) s.second else s.first;
        self.nodes[up] = self.nodes[sibling];
        self.nodes[sibling] = .free;
        self.nodes[from] = .free;

        // Split the target, or the whole dock, with the panel on the drop's side.
        const target = if (drop.target) |p| self.leaf(p) orelse return else self.root;
        const moved = self.add(self.nodes[target]) catch return;
        const placed = self.add(.{ .panel = dragged }) catch return;
        const before = drop.side == .left or drop.side == .top;
        const portion = share(drop);
        self.nodes[target] = .{ .split = .{
            .axis = if (drop.side == .left or drop.side == .right) .row else .column,
            .ratio = if (before) portion else 1 - portion,
            .first = if (before) placed else moved,
            .second = if (before) moved else placed,
        } };
    }

    // --- Grips -------------------------------------------------------------------

    /// Points at panel `panel`'s title, or at no title. Returns whether that changed.
    pub fn hoverTitle(self: *Dock, panel: ?Panel) bool {
        const changed = !std.meta.eql(panel, self.hovered);
        self.hovered = panel;
        return changed;
    }

    /// Glides moved panels into place, and slides grips in beside hovered titles or
    /// the `held` panel being dragged. Returns whether anything is still moving.
    pub fn advance(self: *Dock, held: ?Panel, delta_ms: u64, reduced: bool) bool {
        var moving = self.travel.advance(1, delta_ms, move_ms, reduced);
        for (&self.grip, 0..) |*grip, i| {
            const p: Panel = @intCast(i);
            const shown = self.hovered == p or held == p;
            if (grip.advance(if (shown) 1 else 0, delta_ms, grip_ms, reduced)) moving = true;
        }
        return moving;
    }

    /// How far panel `panel`'s title moves right to make room for its grip.
    pub fn titleShift(self: *const Dock, panel: Panel) i32 {
        return @intFromFloat(@round(grip_width * self.grip[panel].value));
    }

    /// Draws panel `panel`'s grip at the left of its title at (x, y), fading in as it slides.
    pub fn drawGrip(self: *const Dock, c: anytype, panel: Panel, x: i32, y: i32, t: ui.Theme) void {
        const reveal = self.grip[panel].value;
        if (reveal <= 0) return;
        var faint = c;
        faint.opacity *= reveal;
        const size = 14;
        faint.icon(ui.Icon.lucide.grip_vertical, .{ .x = x - 2 + @as(i32, @intFromFloat(@round(-4 * (1 - reveal)))), .y = y + 2, .w = size, .h = size }, t.muted);
    }

    /// Shows where a dragged panel would land.
    pub fn drawDrop(c: anytype, area: Rect, t: ui.Theme) void {
        var faint = c;
        faint.opacity *= 0.16;
        faint.rounded(area, 10, t.ring);
        // A 2 px outline, inset past the corners' curve.
        const line = 2;
        c.pill(.{ .x = area.x + 8, .y = area.y, .w = area.w - 16, .h = line }, t.ring);
        c.pill(.{ .x = area.x + 8, .y = area.y + area.h - line, .w = area.w - 16, .h = line }, t.ring);
        c.pill(.{ .x = area.x, .y = area.y + 8, .w = line, .h = area.h - 16 }, t.ring);
        c.pill(.{ .x = area.x + area.w - line, .y = area.y + 8, .w = line, .h = area.h - 16 }, t.ring);
    }

    /// A divider's line, drawn while it's hovered or dragged.
    pub fn drawDivider(c: anytype, gap: Rect, along: Axis, t: ui.Theme) void {
        const line: Rect = if (along == .row)
            .{ .x = gap.x + @divTrunc(gap.w, 2) - 1, .y = gap.y + 4, .w = 2, .h = gap.h - 8 }
        else
            .{ .x = gap.x + 4, .y = gap.y + @divTrunc(gap.h, 2) - 1, .w = gap.w - 8, .h = 2 };
        c.pill(line, t.ring);
    }
};

fn disjoint(a: Rect, b: Rect) bool {
    return a.x + a.w <= b.x or b.x + b.w <= a.x or a.y + a.h <= b.y or b.y + b.h <= a.y;
}

fn expectTiles(dock: *const Dock, r: Rect, panels: usize) !void {
    const all = dock.layout(r);
    for (all[0..panels], 0..) |a, i| {
        try std.testing.expect(a.w > 0 and a.h > 0);
        try std.testing.expect(a.x >= r.x and a.y >= r.y and a.x + a.w <= r.x + r.w and a.y + a.h <= r.y + r.h);
        for (all[i + 1 .. panels]) |b| try std.testing.expect(disjoint(a, b));
    }
}

test "layouts read back as they were written" {
    const text = "c0.660(r0.220(0,r0.720(1,2)),3)";
    const dock = try Dock.parse(text, 4);
    var buffer: [64]u8 = undefined;
    try std.testing.expectEqualStrings(text, try dock.format(&buffer));
    for ([_][]const u8{ "", "c0.5(0,1", "r0.5(0,0)", "r1.5(0,1)", "r0.5(0,1)x", "r0.5(0,9)" }) |bad| {
        try std.testing.expectError(error.InvalidLayout, Dock.parse(bad, 2));
    }
    // A layout must hold every panel.
    try std.testing.expectError(error.InvalidLayout, Dock.parse("r0.5(0,1)", 3));
}

test "splits share their space by ratio and respect minimums" {
    var dock = try Dock.parse("r0.250(0,1)", 2);
    const r = Rect{ .x = 0, .y = 0, .w = 408, .h = 100 };
    var panels = dock.layout(r);
    try std.testing.expectEqual(@as(i32, 100), panels[0].w);
    try std.testing.expectEqual(@as(i32, 108), panels[1].x);
    dock.min[0] = .{ 150, 0 };
    panels = dock.layout(r);
    try std.testing.expectEqual(@as(i32, 150), panels[0].w);
    // Too narrow for both minimums: they share the room in proportion.
    dock.min[1] = .{ 450, 0 };
    panels = dock.layout(r);
    try std.testing.expectEqual(@as(i32, 100), panels[0].w);
    try expectTiles(&dock, r, 2);
}

test "dragging a divider resizes within the minimums" {
    var dock = try Dock.parse("c0.500(r0.500(0,1),2)", 3);
    const r = Rect{ .x = 0, .y = 0, .w = 408, .h = 408 };
    dock.min[0] = .{ 120, 50 };
    const all = dock.rects(r);
    const row = dock.dividerAt(r, 202, 50).?;
    try std.testing.expectEqual(Dock.Axis.row, dock.axis(row));
    try std.testing.expect(dock.dividerRect(all, row).contains(202, 50));
    dock.resize(r, row, 304, 50);
    try std.testing.expectEqual(@as(i32, 300), dock.layout(r)[0].w);
    dock.resize(r, row, 10, 50);
    try std.testing.expectEqual(@as(i32, 120), dock.layout(r)[0].w);
    const column = dock.dividerAt(r, 300, 202).?;
    try std.testing.expectEqual(Dock.Axis.column, dock.axis(column));
    try std.testing.expect(dock.dividerAt(r, 50, 50) == null);
}

test "panels dock beside, swap with, and run along the edges of others" {
    var dock = try Dock.parse("c0.660(r0.220(0,r0.720(1,2)),3)", 4);
    const r = Rect{ .x = 0, .y = 0, .w = 1200, .h = 800 };
    const panels = dock.layout(r);
    const viewer = panels[1];
    // The middle of a panel swaps; its sides split it.
    const middle = dock.dropAt(r, 0, viewer.x + @divTrunc(viewer.w, 2), viewer.y + @divTrunc(viewer.h, 2)).?;
    try std.testing.expectEqual(Dock.Drop{ .target = 1, .side = .center }, middle);
    try std.testing.expectEqual(Dock.Drop{ .target = 1, .side = .bottom }, dock.dropAt(r, 0, viewer.x + @divTrunc(viewer.w, 2), viewer.y + viewer.h - 5).?);
    try std.testing.expectEqual(Dock.Drop{ .target = null, .side = .left }, dock.dropAt(r, 1, 3, 400).?);
    try std.testing.expect(dock.dropAt(r, 0, panels[0].x + 50, panels[0].y + 50) == null);

    dock.move(r, 0, middle);
    var buffer: [64]u8 = undefined;
    try std.testing.expectEqualStrings("c0.660(r0.220(1,r0.720(0,2)),3)", try dock.format(&buffer));
    try expectTiles(&dock, r, 4);

    // The timeline moves above the viewer; its old place goes to the panels above it.
    dock.move(r, 3, .{ .target = 0, .side = .top });
    try std.testing.expectEqualStrings("r0.220(1,r0.720(c0.500(3,0),2))", try dock.format(&buffer));
    try expectTiles(&dock, r, 4);
    try std.testing.expectEqual(dock.previewRect(r, .{ .target = null, .side = .right }).w, 300);

    // Along the whole right edge.
    dock.move(r, 1, .{ .target = null, .side = .right });
    try std.testing.expectEqualStrings("r0.750(r0.720(c0.500(3,0),2),1)", try dock.format(&buffer));
    try expectTiles(&dock, r, 4);
}

test "grips slide in for the hovered title and stay while dragged" {
    var dock = try Dock.parse("r0.500(0,1)", 2);
    try std.testing.expect(dock.hoverTitle(1));
    try std.testing.expect(!dock.hoverTitle(1));
    _ = dock.advance(null, 1000, false);
    try std.testing.expectEqual(@as(i32, Dock.grip_width), dock.titleShift(1));
    try std.testing.expectEqual(@as(i32, 0), dock.titleShift(0));
    _ = dock.hoverTitle(null);
    _ = dock.advance(1, 1000, false);
    try std.testing.expectEqual(@as(i32, Dock.grip_width), dock.titleShift(1));
}

test "moved panels glide from where they were to their new places" {
    var dock = try Dock.parse("r0.500(0,1)", 2);
    const r = Rect{ .x = 0, .y = 0, .w = 408, .h = 100 };
    const before = dock.layout(r);
    dock.move(r, 0, .{ .target = 1, .side = .center });
    // At first each panel is drawn where it was...
    try std.testing.expectEqual(before[0], dock.frames(r)[0]);
    // ...partway along, it's between its old and new place...
    try std.testing.expect(dock.advance(null, Dock.move_ms / 2, false));
    const x = dock.frames(r)[0].x;
    try std.testing.expect(x > before[0].x and x < before[1].x);
    // ...and then it settles.
    _ = dock.advance(null, Dock.move_ms, false);
    try std.testing.expectEqual(dock.layout(r)[0], dock.frames(r)[0]);
    try std.testing.expectEqual(before[1], dock.frames(r)[0]);
    // Reduced motion skips the glide.
    dock.move(r, 0, .{ .target = 1, .side = .center });
    _ = dock.advance(null, 0, true);
    try std.testing.expectEqual(dock.layout(r)[0], dock.frames(r)[0]);
}
