const std = @import("std");

/// Interruptible scalar transition. Call advance with elapsed time only while active.
pub const Transition = struct {
    value: f32 = 0,
    from: f32 = 0,
    target: f32 = 0,
    elapsed: f32 = 0,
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
        const rem = 1 - t;
        self.value = if (t == 1) to else to + (self.from - to) * rem * rem * rem;
        return t < 1;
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
