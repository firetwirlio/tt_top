"""Switched 4-switch buck-boost plant, integrated exactly over each constant-switch interval.

State x = [iL, vC]. Buck leg node A: Vin (Q1), 0 (Q2), or a body diode during dead time.
Boost leg node B: 0 (Q3), vC (Q4), or a body diode. Synchronous CCM: iL may go negative.
Each interval uses the 3x3 augmented matrix exponential, so the result is exact for the
linear model (no step-size error). Diode direction is taken from iL at the interval start.
"""
from functools import lru_cache

import numpy as np

from .params import Plant

# Leg states
ACTIVE, COMP, DEAD = "A", "C", "D"


def _expm(m):
    """Matrix exponential by scaling and squaring with a Taylor series (small matrices)."""
    norm = np.abs(m).sum(axis=1).max()
    s = max(0, int(np.ceil(np.log2(norm))) + 1) if norm > 0.5 else 0
    a = m / (2 ** s)
    result = np.eye(m.shape[0])
    term = np.eye(m.shape[0])
    for k in range(1, 14):
        term = term @ a / k
        result = result + term
    for _ in range(s):
        result = result @ result
    return result


@lru_cache(maxsize=200_000)
def _transition(connected, va, vb_const, r_load, i_load, tau, p):
    """Transition matrix for one interval: [iL, vC, 1] -> [iL, vC, 1] after tau seconds."""
    g = 0.0 if r_load == float("inf") else 1.0 / r_load
    m = np.zeros((3, 3))
    m[0, 0] = -p.rl / p.L
    m[0, 2] = (va - vb_const) / p.L
    m[1, 1] = -g / p.C
    m[1, 2] = -i_load / p.C
    if connected:
        m[0, 1] = -1.0 / p.L
        m[1, 0] = 1.0 / p.C
    return _expm(m * tau)


class BuckBoostPlant:
    def __init__(self, params=Plant(), il0=0.0, vc0=0.0):
        self.p = params
        self.il = il0
        self.vc = vc0

    def leg_voltages(self, buck, boost, vin):
        """(va, connected, vb_const) for leg states, using the current iL sign for diodes."""
        vd = self.p.vd
        if buck == ACTIVE:
            va = vin
        elif buck == COMP:
            va = 0.0
        else:
            va = -vd if self.il > 0 else vin + vd
        if boost == ACTIVE:          # Q3 on: node B grounded
            connected, vb = False, 0.0
        elif boost == COMP:          # Q4 on: node B = vC
            connected, vb = True, 0.0
        elif self.il > 0:            # Q4 body diode
            connected, vb = True, vd
        else:                        # Q3 body diode
            connected, vb = False, -vd
        return va, connected, vb

    def step(self, buck, boost, vin, r_load, i_load, n_clks, tclk):
        """Advance n_clks clock periods with the given leg states."""
        if n_clks <= 0:
            return
        va, connected, vb = self.leg_voltages(buck, boost, vin)
        t = _transition(connected, round(va, 3), round(vb, 3), r_load, i_load, n_clks * tclk, self.p)
        il = t[0, 0] * self.il + t[0, 1] * self.vc + t[0, 2]
        vc = t[1, 0] * self.il + t[1, 1] * self.vc + t[1, 2]
        self.il, self.vc = il, vc

    def iout(self, r_load, i_load):
        g = 0.0 if r_load == float("inf") else 1.0 / r_load
        return self.vc * g + i_load

    def vout(self, boost, r_load, i_load):
        """Output voltage including the ESR drop of the cap current."""
        ic = (self.il if boost != ACTIVE else 0.0) - self.iout(r_load, i_load)
        return self.vc + self.p.esr * ic
