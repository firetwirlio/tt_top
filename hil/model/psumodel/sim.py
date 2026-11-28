"""Closed-loop simulation, one PWM period at a time, clock-accurate edges.

Per period k:
  1. Apply the duty computed earlier (shadow registers update at the period boundary).
  2. Integrate the plant over each constant-switch interval; ch0 (Vout) is sampled at
     ADC_CFG.sample_point and ch1 (Iout) one conversion later.
  3. The controller result is ready at sample_point + 2 * conv_clks + compute_clks. If that is
     inside the period it applies at k+1, otherwise one period later (extra delay).
  4. Scenario.firmware (a firmware.FirmwareCc) is the firmware CC loop: it sees each period's
     Iout and sets the VSET the controller uses from the next update on.
The controller is CV-only unless Controller.cv_only is False (legacy CV/CC, for comparison).
"""
from collections import deque
from dataclasses import dataclass, field
from typing import Callable, Optional, Union

import numpy as np

from .adc import AdcModel
from .controller import CvCcController
from .firmware import FirmwareCc, FirmwareCcState
from .dpwm import ModeMapper, dithered, period_segments
from .params import Adc, Controller, Mapping, Plant, Timing
from .plant import BuckBoostPlant

Num = Union[float, Callable[[int], float]]


def _at(x, k):
    return x(k) if callable(x) else x


@dataclass
class Scenario:
    periods: int
    vin: Num = 12.0             # V
    r_load: Num = float("inf")  # ohm
    i_load: Num = 0.0           # A, constant-current part of the load
    vset: Num = 12.0            # V target
    iset: Num = 3.0             # A limit (legacy CV/CC controller only)
    firmware: Optional[FirmwareCc] = None   # firmware CC loop (lowers VSET)
    open_loop_u: Optional[Num] = None   # bypass the controller (u in 1/16 counts)
    vc0: float = 0.0
    il0: float = 0.0


@dataclass
class Trace:
    vout: np.ndarray            # Vout at the ch0 sample instant
    iout: np.ndarray            # Iout at the ch1 sample instant
    vmin: np.ndarray            # min/max Vout over the period (at interval edges)
    vmax: np.ndarray
    il_end: np.ndarray
    u: np.ndarray
    mode: list
    cc: np.ndarray
    v_code: np.ndarray
    i_code: np.ndarray
    vset_code: np.ndarray       # VSET code the controller used this period
    tsw: float
    meta: dict = field(default_factory=dict)

    @property
    def t(self):
        return np.arange(len(self.vout)) * self.tsw


class Simulator:
    def __init__(self, ctrl: Controller, plant=Plant(), timing=Timing(), adc=Adc(), mapping=Mapping()):
        self.ctrl_cfg, self.plant_p, self.t, self.adc_p, self.map_p = ctrl, plant, timing, adc, mapping

    def delay_periods(self):
        ready = self.adc_p.sample_point + 2 * self.adc_p.conv_clks + self.ctrl_cfg.compute_clks
        return 1 + (ready - 1) // self.t.period

    def run(self, s: Scenario) -> Trace:
        t, ap = self.t, self.adc_p
        plant = BuckBoostPlant(self.plant_p, s.il0, s.vc0)
        adc = AdcModel(ap)
        mapper = ModeMapper(t, self.map_p)
        ctl = CvCcController(self.ctrl_cfg)
        delay = self.delay_periods()
        pending = deque([0] * delay)    # u values waiting to be applied
        tclk = t.tclk
        n = s.periods
        rec = {k: np.zeros(n) for k in ("vout", "iout", "vmin", "vmax", "il_end", "u", "cc", "v_code", "i_code", "vset_code")}
        modes = []
        fw = FirmwareCcState(s.firmware) if s.firmware else None
        s0, s1 = ap.sample_point, ap.sample_point + ap.conv_clks
        for k in range(n):
            vin, r, il = _at(s.vin, k), _at(s.r_load, k), _at(s.i_load, k)
            u = pending.popleft()
            mapper.update_mode(u)
            d1, d2 = mapper.duties(u)
            c1, c2 = dithered(d1, k, t.dither), dithered(d2, k, t.dither)
            vmin, vmax = np.inf, -np.inf
            v_meas = i_meas = None
            for lo, hi, sa, sb in period_segments(c1, c2, t):
                pos = lo
                for cut in (s0, s1):
                    if pos <= cut < hi:
                        plant.step(sa, sb, vin, r, il, cut - pos, tclk)
                        pos = cut
                        if cut == s0:
                            v_meas = plant.vout(sb, r, il)
                        else:
                            i_meas = plant.iout(r, il)
                plant.step(sa, sb, vin, r, il, hi - pos, tclk)
                vo = plant.vout(sb, r, il)
                vmin, vmax = min(vmin, vo), max(vmax, vo)
            vc, ic = adc.v_code(v_meas), adc.i_code(i_meas)
            if s.open_loop_u is not None:
                u_next = int(_at(s.open_loop_u, k))
                ctl.cc_active = False
            else:
                ctl.vset = min(4095, int(_at(s.vset, k) / ap.v_fs * 4096))
                if fw:
                    ctl.vset = fw.applied if fw.applied is not None else ctl.vset
                ctl.iset = min(4095, int(_at(s.iset, k) / ap.i_fs * 4096))
                u_next = ctl.step(vc, ic, mapper.mode)
            pending.append(u_next)
            vset_used = ctl.vset
            if fw:
                fw.step(k, v_meas, i_meas, min(4095, int(_at(s.vset, k) / ap.v_fs * 4096)))
            for key, val in (("vout", v_meas), ("iout", i_meas), ("vmin", vmin), ("vmax", vmax),
                             ("il_end", plant.il), ("u", u), ("cc", ctl.cc_active),
                             ("v_code", vc), ("i_code", ic), ("vset_code", vset_used)):
                rec[key][k] = val
            modes.append(mapper.mode)
        return Trace(mode=modes, tsw=t.tsw, meta={"delay_periods": delay}, **rec)
