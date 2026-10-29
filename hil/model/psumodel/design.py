"""Operating points, run metrics and a simulation-based gain tuner."""
from dataclasses import dataclass, replace

import numpy as np

from .params import Adc, Controller, Gains
from .sim import Scenario, Simulator

MODES = ("buck", "bb", "boost")


@dataclass(frozen=True)
class OpPoint:
    """CV operating point: Vin, Vout target, full-load current (power-system.md Part 1)."""
    name: str
    mode: str
    vin: float
    vout: float
    i_full: float

    @property
    def r_full(self):
        return self.vout / self.i_full


OP_POINTS = {
    "buck": OpPoint("buck 20->12 V, 3 A", "buck", 20.0, 12.0, 3.0),
    "bb": OpPoint("buck-boost 12->12 V, 2.4 A", "bb", 12.0, 12.0, 2.4),
    "boost": OpPoint("boost 5->15 V, 0.9 A", "boost", 5.0, 15.0, 0.9),
}

SS_PERIODS = 3600       # soft start + settle (boost settles slowly)
STEP_AT = 4000          # 10% -> 90% load step (20 ms)
STEP_BACK = 6000        # 90% -> 10% (30 ms)
TOTAL = 7500


def load_step_scenario(op: OpPoint, iset=3.0):
    r_light, r_heavy = op.vout / (0.1 * op.i_full), op.vout / (0.9 * op.i_full)
    return Scenario(periods=TOTAL, vin=op.vin, vset=op.vout, iset=iset,
                    r_load=lambda k: r_heavy if STEP_AT <= k < STEP_BACK else r_light)


@dataclass
class Metrics:
    final_mode: str
    ss_overshoot: float     # V above target during soft start
    lc_pp: float            # V, peak-peak of sampled Vout before the step (limit cycle)
    dip: float              # V, max drop after the 10->90 % step
    peak: float             # V, max rise after the 90->10 % step
    settle_ms: float        # ms after the step to stay within +-band
    sse: float              # V, mean error before the step
    stable: bool

    def as_row(self):
        return {k: (round(v, 4) if isinstance(v, float) else v) for k, v in self.__dict__.items()}


def metrics(tr, op: OpPoint, lsb: float) -> Metrics:
    v = tr.vout
    tsw_ms = tr.tsw * 1e3
    pre = v[STEP_AT - 300:STEP_AT]
    band = max(3 * lsb, 0.02 * op.vout)
    after = v[STEP_AT:STEP_BACK]
    outside = np.nonzero(np.abs(after - op.vout) > band)[0]
    settle = (outside[-1] + 1) * tsw_ms if len(outside) else 0.0
    tail = v[-300:]
    stable = (np.ptp(tail) < max(6 * lsb, 0.05 * op.vout)) and settle < (STEP_BACK - STEP_AT) * tsw_ms * 0.8
    return Metrics(
        final_mode=tr.mode[STEP_AT - 1],
        ss_overshoot=float(max(0.0, v[:STEP_AT].max() - op.vout)),
        lc_pp=float(np.ptp(pre)),
        dip=float(op.vout - after.min()),
        peak=float(v[STEP_BACK:].max() - op.vout),
        settle_ms=float(settle),
        sse=float(pre.mean() - op.vout),
        stable=bool(stable),
    )


def cost(m: Metrics, op: OpPoint):
    if not m.stable or m.final_mode != op.mode:
        return 1e9
    return m.dip + m.peak + 0.5 * m.ss_overshoot + 2 * m.lc_pp + 0.2 * m.settle_ms + abs(m.sse)


KP_GRID = (0, 4, 8, 16, 32, 64, 128, 255)
KI_GRID = (2, 4, 8, 16, 32, 64, 128, 255)


def default_gains():
    g = Gains(kp=16, ki=16)
    return {m: g for m in MODES}


def tune(base: Controller, adc=Adc(), kp_grid=KP_GRID, ki_grid=KI_GRID, kd=0, log=None):
    """Grid-search CV gains per mode (buck, then bb, then boost), keeping earlier picks."""
    v = dict(base.v_gains or default_gains())
    i = dict(base.i_gains or default_gains())
    results = {}
    for mode in MODES:
        op = OP_POINTS[mode]
        lsb = adc.v_fs / (1 << adc.bits)
        best = None
        for kp in kp_grid:
            for ki in ki_grid:
                v[mode] = Gains(kp, ki, kd)
                ctrl = replace(base, v_gains=dict(v), i_gains=dict(i))
                m = metrics(Simulator(ctrl, adc=adc).run(load_step_scenario(op)), op, lsb)
                c = cost(m, op)
                if best is None or c < best[0]:
                    best = (c, Gains(kp, ki, kd), m)
        v[mode] = best[1]
        i[mode] = best[1]   # CC loop starts from the CV pick; checked separately in the report
        results[mode] = best
        if log:
            log(f"tune {mode}: {best[1]} cost={best[0]:.3f} {best[2].as_row()}")
    return replace(base, v_gains=v, i_gains=i), results
