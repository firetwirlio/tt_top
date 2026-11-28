"""DPWM, dead time, 4-bit dither and the controller-output -> leg-duty mapping.

Controller output u is in 1/16 clock counts (the DUTY register format: 10 b integer + 4 b
dither), so u = F = 16 * period is 100 % buck-leg duty. Integer mapping per the mode_fsm
contract (docs/ai/contract-drafts/mode_fsm.md, accepted 2026-11-17), with
T1 = 16 * (period - buck_bb), T2 = T1 + 16 * bb_boost, D1MAX = F - 16, D2MAX = F - F/4:
  buck:  D1 = min(u, T1 + HYST, D1MAX),  D2 = 0                      (M = D1)
  bb:    D1 = min(T1, D1MAX),            D2 = clamp(u - T1, 0, D2MAX) (M = D1 / (1 - D2))
  boost: D1 = D1MAX,                     D2 = clamp(u - F, 0, D2MAX)
D1 never reaches 100 %, so Q1 turns off every period (Q1 max-on watchdog). M steps by about
1.6 % at T2 (no continuity offset); the step lies inside the hysteresis band and pushes u away
from the boundary in both directions. Mode changes use hysteresis HYST on u.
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
    """Mode FSM (hysteresis) + u -> (d1, d2) in 1/16 counts. Integer only, as mode_fsm."""

    MODES = {1: BUCK, 2: BB, 3: BOOST}

    def __init__(self, timing=Timing(), m=Mapping()):
        self.t, self.m = timing, m
        period = timing.period
        self.full = 16 * period
        self.t1 = 16 * max(period - m.buck_bb, 0)
        self.t2 = self.t1 + 16 * m.bb_boost
        self.h = m.hyst
        self.d1max = self.full - 16
        self.d2max = self.full - (self.full >> 2)
        self.force = self.MODES.get(m.mode_force)
        self.reset()

    def reset(self):
        """run = 0: the auto state returns to buck (or holds mode_force)."""
        self.mode = self.force or BUCK

    def update_mode(self, u):
        """One update per u_valid, at most one step."""
        if self.force:
            self.mode = self.force
        elif self.mode == BUCK and u > self.t1 + self.h:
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
        u = int(u)
        if self.mode == BUCK:
            return min(u, self.t1 + self.h, self.d1max), 0
        if self.mode == BB:
            return min(self.t1, self.d1max), min(max(u - self.t1, 0), self.d2max)
        return self.d1max, min(max(u - self.full, 0), self.d2max)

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
