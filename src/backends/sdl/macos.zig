//! macOS window chrome: a title bar that blends into the app, with traffic
//! lights that the app reveals. It talks to AppKit through the Objective-C
//! runtime SDL already loads, so building needs no macOS SDK.
const std = @import("std");
const builtin = @import("builtin");
const c = @import("sdl");
const Rect = @import("chezui").Rect;

pub const available = builtin.os.tag == .macos and builtin.cpu.arch == .aarch64;

const Id = *anyopaque;
const Sel = *anyopaque;
const NSRect = extern struct { x: f64, y: f64, w: f64, h: f64 };
const NSPoint = extern struct { x: f64, y: f64 };

const full_size_content_view: usize = 1 << 15;
const title_hidden: isize = 1;
const toolbar_style_unified: isize = 1;
const separator_none: isize = 1;
const buttons = [_]isize{ 0, 1, 2 }; // close, minimize, zoom

/// Argument lists for the messages sent here, after the receiver and selector.
const None = @TypeOf(.{});
const Flag = struct { bool };
const Int = struct { isize };
const Mask = struct { usize };
const Float = struct { f64 };
const Object = struct { ?Id };
const RectIn = struct { NSRect, ?Id };
const At = struct { NSPoint };

const Runtime = struct {
    register: *const fn ([*:0]const u8) callconv(.c) Sel,
    class: *const fn ([*:0]const u8) callconv(.c) ?Id,
    send: *const anyopaque,

    fn load() ?Runtime {
        // RTLD_DEFAULT on macOS: search every image the process has loaded.
        const everywhere: ?*anyopaque = @ptrFromInt(@as(usize, @bitCast(@as(isize, -2))));
        const register = std.c.dlsym(everywhere, "sel_registerName") orelse return null;
        const class = std.c.dlsym(everywhere, "objc_getClass") orelse return null;
        const send = std.c.dlsym(everywhere, "objc_msgSend") orelse return null;
        return .{ .register = @ptrCast(@alignCast(register)), .class = @ptrCast(@alignCast(class)), .send = send };
    }

    /// Sends `name` to `target`. `Fn` is the method's C signature after the
    /// receiver and selector; arm64 requires the exact one.
    fn call(self: Runtime, comptime R: type, comptime Args: type, target: Id, name: [*:0]const u8, args: Args) R {
        const Fn = switch (Args) {
            None => fn (Id, Sel) callconv(.c) R,
            Flag => fn (Id, Sel, bool) callconv(.c) R,
            Int => fn (Id, Sel, isize) callconv(.c) R,
            Mask => fn (Id, Sel, usize) callconv(.c) R,
            Float => fn (Id, Sel, f64) callconv(.c) R,
            Object => fn (Id, Sel, ?Id) callconv(.c) R,
            RectIn => fn (Id, Sel, NSRect, ?Id) callconv(.c) R,
            At => fn (Id, Sel, NSPoint) callconv(.c) R,
            else => @compileError("add this signature"),
        };
        const function: *const Fn = @ptrCast(@alignCast(self.send));
        return @call(.auto, function, .{ target, self.register(name) } ++ args);
    }
};

fn nsWindow(window: *c.SDL_Window) ?Id {
    const properties = c.SDL_GetWindowProperties(window);
    return c.SDL_GetPointerProperty(properties, c.SDL_PROP_WINDOW_COCOA_WINDOW_POINTER, null);
}

/// The view that holds the traffic lights.
fn container(r: Runtime, window: Id) ?Id {
    const close = r.call(?Id, Int, window, "standardWindowButton:", .{buttons[0]}) orelse return null;
    const bar = r.call(?Id, None, close, "superview", .{}) orelse return null;
    return r.call(?Id, None, bar, "superview", .{});
}

/// Hides the title and lets the app draw under a transparent title bar. An
/// empty unified toolbar makes the title bar taller, so lights placed lower
/// still sit inside it and take clicks. The lights start hidden.
pub fn integrate(window: *c.SDL_Window) bool {
    if (!available) return false;
    const r = Runtime.load() orelse return false;
    const w = nsWindow(window) orelse return false;
    const mask = r.call(usize, None, w, "styleMask", .{});
    r.call(void, Mask, w, "setStyleMask:", .{mask | full_size_content_view});
    r.call(void, Flag, w, "setTitlebarAppearsTransparent:", .{true});
    r.call(void, Int, w, "setTitleVisibility:", .{title_hidden});
    if (r.class("NSToolbar")) |class| {
        const toolbar = r.call(Id, None, class, "new", .{});
        r.call(void, Object, w, "setToolbar:", .{toolbar});
        r.call(void, Int, w, "setToolbarStyle:", .{toolbar_style_unified});
    }
    r.call(void, Int, w, "setTitlebarSeparatorStyle:", .{separator_none});
    show(window, false, true);
    return true;
}

/// Where the app wants the traffic lights: the first one's left edge, and the
/// line they're centered on, in window points from the top left.
var placement: ?struct { x: f64, center: f64 } = null;

/// Moves the traffic lights so they line up with the app's header instead of
/// AppKit's corner position. Applied again whenever they're shown.
pub fn place(window: *c.SDL_Window, x: i32, center: i32) void {
    if (!available) return;
    placement = .{ .x = @floatFromInt(x), .center = @floatFromInt(center) };
    const r = Runtime.load() orelse return;
    const w = nsWindow(window) orelse return;
    apply(r, w);
}

fn apply(r: Runtime, w: Id) void {
    const target = placement orelse return;
    const content = r.call(?Id, None, w, "contentView", .{}) orelse return;
    const height = r.call(NSRect, None, content, "frame", .{}).h;
    // Keep AppKit's spacing between the lights, measured from the first one.
    var first: ?f64 = null;
    for (buttons) |kind| {
        const button = r.call(?Id, Int, w, "standardWindowButton:", .{kind}) orelse continue;
        const parent = r.call(?Id, None, button, "superview", .{}) orelse continue;
        const frame = r.call(NSRect, None, button, "frame", .{});
        const in_window = r.call(NSRect, RectIn, parent, "convertRect:toView:", .{ frame, null });
        const origin = first orelse in_window.x;
        if (first == null) first = origin;
        const wanted = NSRect{ .x = target.x + in_window.x - origin, .y = height - target.center - frame.h / 2, .w = frame.w, .h = frame.h };
        const local = r.call(NSRect, RectIn, parent, "convertRect:fromView:", .{ wanted, null });
        r.call(void, At, button, "setFrameOrigin:", .{NSPoint{ .x = @round(local.x), .y = @round(local.y) }});
    }
}

/// Shows or hides the traffic lights. Hidden, they take no clicks, so the app
/// receives everything under the title bar.
pub fn show(window: *c.SDL_Window, visible: bool, reduced: bool) void {
    if (!available) return;
    const r = Runtime.load() orelse return;
    const w = nsWindow(window) orelse return;
    const view = container(r, w) orelse return;
    // AppKit lays the lights out again on its own; put them back first.
    if (visible) apply(r, w);
    r.call(void, Flag, view, "setHidden:", .{!visible});
    if (!visible or reduced) {
        r.call(void, Float, view, "setAlphaValue:", .{1});
        return;
    }
    r.call(void, Float, view, "setAlphaValue:", .{0});
    const animator = r.call(Id, None, view, "animator", .{});
    r.call(void, Float, animator, "setAlphaValue:", .{1});
}

/// The traffic lights' bounds in window points, measured from the top left.
pub fn bounds(window: *c.SDL_Window) ?Rect {
    if (!available) return null;
    const r = Runtime.load() orelse return null;
    const w = nsWindow(window) orelse return null;
    const content = r.call(?Id, None, w, "contentView", .{}) orelse return null;
    // The title bar is laid out lazily; measure its final layout.
    if (r.call(?Id, None, content, "superview", .{})) |frame| r.call(void, None, frame, "layoutSubtreeIfNeeded", .{});
    apply(r, w);
    const height = r.call(NSRect, None, content, "frame", .{}).h;
    var x0: f64 = std.math.inf(f64);
    var x1: f64 = -std.math.inf(f64);
    var y0: f64 = std.math.inf(f64);
    var y1: f64 = -std.math.inf(f64);
    for (buttons) |kind| {
        const button = r.call(?Id, Int, w, "standardWindowButton:", .{kind}) orelse continue;
        const local = r.call(NSRect, None, button, "bounds", .{});
        const frame = r.call(NSRect, RectIn, button, "convertRect:toView:", .{ local, null });
        x0 = @min(x0, frame.x);
        x1 = @max(x1, frame.x + frame.w);
        // AppKit measures from the bottom.
        y0 = @min(y0, height - frame.y - frame.h);
        y1 = @max(y1, height - frame.y);
    }
    if (x1 < x0) return null;
    return .{ .x = @intFromFloat(@round(x0)), .y = @intFromFloat(@round(y0)), .w = @intFromFloat(@round(x1 - x0)), .h = @intFromFloat(@round(y1 - y0)) };
}
