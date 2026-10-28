"""DPWM, dead time, 4-bit dither and the controller-output -> leg-duty mapping.

Controller output u is in 1/16 clock counts (the DUTY register format: 10 b integer + 4 b
dither), so u = 16 * period is 100 % buck-leg duty. Regions (Mapping params):
  buck:  D1 = u,           D2 = 0                     (M = D1)
  bb:    D1 = d_buck_max,  D2 = u - d_buck_max        (M = D1 / (1 - D2))
  boost: D1 = 1,           D2 = u - (d_buck_max + d_bb_span) + d2_b0
d2_b0 makes M continuous between bb and boost. Mode changes use hysteresis on u.
"""
from .params import Mapping, Timing
from .plant import ACTIVE, COMP, DEAD

BUCK, BB, BOOST = "buck", "bb", "boost"


def bitrev4(k):
    k &= 15
    return ((k & 1) << 3) | ((k & 2) << 1) | ((k & 4) >> 1) | ((k & 8) >> 3)


def dithered(duty16, period_index, enabled):
    """Integer counts for this period from a 10.4 duty, spreading the fraction over 16 periods."""
    integer, frac = duty16 >> 4, duty16 & 15
    if enabled and bitrev4(period_index) < frac:
        integer += 1
    return integer


def leg_segments(d, n, dt_rise, dt_fall):
    """[(start, end, state)] over one period for a leg whose ACTIVE switch is on for c < d."""
    if d <= 0:
        return [(0, n, COMP)]
    if d >= n:
        return [(0, n, ACTIVE)]
    segs = []
    a_start = min(dt_rise, d)
    segs.append((0, a_start, DEAD))
    if d > a_start:
        segs.append((a_start, d, ACTIVE))
    c_start = min(d + dt_fall, n)
    segs.append((d, c_start, DEAD))
    if n > c_start:
        segs.append((c_start, n, COMP))
    return [s for s in segs if s[1] > s[0]]


class ModeMapper:
    """Mode FSM (hysteresis) + u -> (d1, d2) in 1/16 counts."""

    def __init__(self, timing=Timing(), m=Mapping()):
        self.t, self.m = timing, m
        self.full = 16 * timing.period
        self.t1 = m.d_buck_max * self.full
        self.t2 = (m.d_buck_max + m.d_bb_span) * self.full
        self.h = m.hyst * self.full
        self.d2_b0 = 1.0 - (1.0 - m.d_bb_span) / m.d_buck_max
        self.mode = BUCK

    def update_mode(self, u):
        if self.mode == BUCK and u > self.t1 + self.h:
            self.mode = BB
        elif self.mode == BB and u < self.t1 - self.h:
            self.mode = BUCK
        elif self.mode == BB and u > self.t2 + self.h:
            self.mode = BOOST
        elif self.mode == BOOST and u < self.t2 - self.h:
            self.mode = BB
        return self.mode

    def duties(self, u):
        """Return (d1, d2) in 1/16 counts for the current mode."""
        f, m = self.full, self.m
        if self.mode == BUCK:
            return int(min(u, m.d_buck_hard * f)), 0
        if self.mode == BB:
            return int(m.d_buck_max * f), int(min(max(u - self.t1, 0), m.d_boost_max * f))
        d2 = u - self.t2 + self.d2_b0 * f
        return f, int(min(max(d2, 0), m.d_boost_max * f))

    @staticmethod
    def ratio(d1, d2, full):
        """Ideal conversion ratio M = D1 / (1 - D2)."""
        return (d1 / full) / (1.0 - d2 / full)


def period_segments(d1_counts, d2_counts, timing):
    """Merged [(start, end, buck_state, boost_state)] for one period."""
    n = timing.period
    a = leg_segments(d1_counts, n, timing.dt_rise, timing.dt_fall)
    b = leg_segments(d2_counts, n, timing.dt_rise, timing.dt_fall)
    edges = sorted({0, n} | {s for s, _, _ in a} | {s for s, _, _ in b})
    out = []
    for lo, hi in zip(edges, edges[1:]):
        sa = next(st for s, e, st in a if s <= lo < e)
        sb = next(st for s, e, st in b if s <= lo < e)
        out.append((lo, hi, sa, sb))
    return out
