const std = @import("std");

/// A CSS `cubic-bezier(x1, y1, x2, y2)` timing function.
pub const Ease = struct {
    x1: f32,
    y1: f32,
    x2: f32,
    y2: f32,

    /// Tailwind's default `transition` timing and `ease-in-out`.
    pub const standard: Ease = .{ .x1 = 0.4, .y1 = 0, .x2 = 0.2, .y2 = 1 };
    pub const linear: Ease = .{ .x1 = 0, .y1 = 0, .x2 = 1, .y2 = 1 };
    /// Coss drawers: a fast start that settles softly.
    pub const drawer: Ease = .{ .x1 = 0.32, .y1 = 0.72, .x2 = 0, .y2 = 1 };
    /// Coss toasts: an expressive ease-out.
    pub const toast: Ease = .{ .x1 = 0.22, .y1 = 1, .x2 = 0.36, .y2 = 1 };
    /// Coss toast re-notify pulses.
    pub const pulse: Ease = .{ .x1 = 0.5, .y1 = 1, .x2 = 0.89, .y2 = 1 };

    fn curve(a: f32, b: f32, t: f32) f32 {
        const u = 1 - t;
        return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t;
    }

    fn slope(a: f32, b: f32, t: f32) f32 {
        const u = 1 - t;
        return 3 * u * u * a + 6 * u * t * (b - a) + 3 * t * t * (1 - b);
    }

    /// Progress at elapsed fraction `x`, both in [0, 1].
    pub fn at(self: Ease, x: f32) f32 {
        if (x <= 0) return 0;
        if (x >= 1) return 1;
        // Newton's method converges quickly for monotonic CSS curves; bisection covers flat slopes.
        var t = x;
        for (0..6) |_| {
            const d = slope(self.x1, self.x2, t);
            if (@abs(d) < 1e-5) break;
            t = std.math.clamp(t - (curve(self.x1, self.x2, t) - x) / d, 0, 1);
        }
        if (@abs(curve(self.x1, self.x2, t) - x) > 1e-4) {
            var lo: f32 = 0;
            var hi: f32 = 1;
            for (0..24) |_| {
                t = (lo + hi) / 2;
                if (curve(self.x1, self.x2, t) < x) lo = t else hi = t;
            }
        }
        return curve(self.y1, self.y2, t);
    }
};

/// Durations used by Coss components, in milliseconds.
pub const duration = struct {
    /// Popovers, tooltips, preview cards and focus rings (Tailwind's default 150 ms).
    pub const popup: u16 = 150;
    pub const switch_thumb: u16 = 150;
    /// Dialogs, alert dialogs, command palettes and sheets.
    pub const modal: u16 = 200;
    pub const disclosure: u16 = 200;
    pub const tabs: u16 = 200;
    pub const sidebar: u16 = 200;
    pub const drawer: u16 = 450;
    pub const toast: u16 = 500;
    pub const progress: u16 = 500;
    pub const scrollbar_in: u16 = 100;
    pub const scrollbar_hide_delay: u16 = 300;
    pub const skeleton_cycle: u16 = 2000;
    pub const spinner_turn: u16 = 1000;
    /// Base UI's hover delays before a tooltip or preview card opens or closes.
    pub const tooltip_delay: u16 = 600;
    pub const preview_open_delay: u16 = 600;
    pub const preview_close_delay: u16 = 300;
    /// Base UI's default toast lifetime.
    pub const toast_timeout: u16 = 5000;
};

/// Interruptible scalar transition. Call advance with elapsed time only while active.
/// Reversing mid-flight starts the new curve from the current value, so motion never jumps.
pub const Transition = struct {
    value: f32 = 0,
    from: f32 = 0,
    target: f32 = 0,
    elapsed: f32 = 0,
    ease: Ease = Ease.standard,

    pub fn advance(self: *Transition, to: f32, delta_ms: u64, duration_ms: u16, reduced: bool) bool {
        if (to != self.target) {
            self.from = self.value;
            self.target = to;
            self.elapsed = 0;
        }
        if (reduced or duration_ms == 0) {
            self.value = to;
            return false;
        }
        if (self.value == to) return false;
        self.elapsed += @floatFromInt(delta_ms);
        const t = @min(1, self.elapsed / @as(f32, @floatFromInt(duration_ms)));
        self.value = if (t == 1) to else self.from + (to - self.from) * self.ease.at(t);
        return t < 1;
    }

    /// Jump to a value without animating, for example when a drag ends at a new position.
    pub fn set(self: *Transition, value: f32) void {
        self.value = value;
        self.from = value;
        self.target = value;
        self.elapsed = 0;
    }
};

/// Appearance of a popup at reveal progress `value`: Coss's `data-starting-style`
/// and `data-ending-style` interpolated toward the settled state.
pub const Presence = struct {
    opacity: f32,
    scale: f32,
    dx: f32,
    dy: f32,

    /// `opacity-0 scale-98`, optionally with a translation in logical pixels.
    pub fn of(value: f32, start_scale: f32, offset_x: f32, offset_y: f32) Presence {
        const hidden = 1 - value;
        return .{ .opacity = value, .scale = 1 - (1 - start_scale) * hidden, .dx = offset_x * hidden, .dy = offset_y * hidden };
    }
};

test "reversal preserves position; reduced motion settles immediately" {
    var tr = Transition{};
    try std.testing.expect(tr.advance(1, 40, 180, false));
    const mid = tr.value;
    try std.testing.expect(tr.advance(0, 0, 180, false) and tr.value == mid);
    try std.testing.expect(tr.advance(0, 40, 180, false) and tr.value < mid);
    try std.testing.expect(!tr.advance(1, 0, 180, true) and tr.value == 1);
}

test "cubic-bezier curves match CSS reference points" {
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), Ease.linear.at(0.5), 1e-4);
    // Values from the CSS cubic-bezier(.4,0,.2,1) and (.22,1,.36,1) curves.
    try std.testing.expectApproxEqAbs(@as(f32, 0.7755), Ease.standard.at(0.5), 2e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 0.9614), Ease.toast.at(0.5), 2e-3);
    var previous: f32 = 0;
    for (1..101) |i| {
        const y = Ease.drawer.at(@as(f32, @floatFromInt(i)) / 100);
        try std.testing.expect(y >= previous);
        previous = y;
    }
}
