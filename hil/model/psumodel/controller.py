"""Fixed-point CV/CC controller: PI(D) per loop, min-select, bumpless transfer, soft start.

Integer arithmetic only, mirroring what the bit-serial MAC computes once per PWM period:
  p   = (KP * e) >> kp_shift
  acc += KI * e                          (acc holds 2^ki_shift fraction bits)
  i   = acc >> ki_shift, clamped to +-INT_LIMIT
  d   = (KD * (e - e_prev)) >> kd_shift
  u   = clamp(p + i + d, 0, u_max)
Both loops compute every period; the lower u wins. The losing loop's integrator tracks the
applied u, so a crossover is bumpless. The winning loop stops integrating while u is
saturated in the direction of its error (anti-windup).
"""
from dataclasses import dataclass

from .params import Controller, Format, Gains


def _shr(x, s):
    """Arithmetic shift right (floor), as in RTL."""
    return x >> s if s >= 0 else x << -s


@dataclass
class LoopState:
    acc: int = 0
    e_prev: int = 0


class Loop:
    def __init__(self, fmt: Format):
        self.f = fmt
        self.s = LoopState()

    def integral(self):
        return _shr(self.s.acc, self.f.ki_shift)

    def terms(self, e, g: Gains):
        p = _shr(g.kp * e, self.f.kp_shift)
        d = _shr(g.kd * (e - self.s.e_prev), self.f.kd_shift) if g.kd else 0
        return p, d

    def output(self, e, g: Gains):
        p, d = self.terms(e, g)
        return p + self.integral() + d

    def integrate(self, e, g: Gains, u_sat_hi, u_sat_lo):
        if (u_sat_hi and e > 0) or (u_sat_lo and e < 0):
            return
        lim = self.f.int_limit << self.f.ki_shift
        self.s.acc = max(-lim, min(lim, self.s.acc + g.ki * e))

    def track(self, u):
        """Set the integrator to the applied u. This loop's output is then u + p + d, so it
        stays out of the min-select while its error is positive and takes over smoothly
        as its error crosses zero."""
        i = max(-self.f.int_limit, min(self.f.int_limit, u))
        self.s.acc = i << self.f.ki_shift


class CvCcController:
    def __init__(self, cfg: Controller, vset=0, iset=4095):
        self.cfg = cfg
        self.f = cfg.fmt
        self.v = Loop(self.f)
        self.i = Loop(self.f)
        self.vset = vset          # VSET target, 12-bit code
        self.iset = iset          # ISET limit, 12-bit code
        self.vref = 0             # soft-start ramp
        self.u = 0
        self.cc_active = False

    @property
    def ss_done(self):
        return self.vref == self.vset

    def step(self, v_code, i_code, mode, *, cv_trim=0):
        step = self.cfg.ss_rate
        if self.vref < self.vset:
            self.vref = min(self.vset, self.vref + step)
        elif self.vref > self.vset:
            self.vref = max(self.vset, self.vref - step)
        gv, gi = self.cfg.v_gains[mode], self.cfg.i_gains[mode]
        ev, ei = self.vref - v_code, self.iset - i_code
        # An optional host load estimate adjusts only CV demand. The CC selector,
        # output clamp, anti-windup and integrator tracking still see the combined demand.
        uv, ui = self.v.output(ev, gv) + cv_trim, self.i.output(ei, gi)
        cc = ui < uv
        u_raw = ui if cc else uv
        u = max(0, min(self.f.u_max, u_raw))
        hi, lo = u_raw >= self.f.u_max, u_raw <= 0
        if cc:
            self.i.integrate(ei, gi, hi, lo)
            self.v.track(u)
        else:
            self.v.integrate(ev, gv, hi, lo)
            self.i.track(u)
        self.v.s.e_prev, self.i.s.e_prev = ev, ei
        self.u, self.cc_active = u, cc
        return u

    @staticmethod
    def fits(g: Gains, bits):
        return all(0 <= k < (1 << bits) for k in (g.kp, g.ki, g.kd))
