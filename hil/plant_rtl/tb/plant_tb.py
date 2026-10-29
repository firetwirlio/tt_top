#!/usr/bin/env python3
"""hil_plant contract testbench: stimulus generator and checker (verifier side).

    plant_tb.py gen <dir>      write <dir>/stim.txt for tb_buckboost_plant.sv
    plant_tb.py check <dir>    read <dir>/dump.txt, print @@CHECK lines, exit 1 on any FAIL

Both steps build the same deterministic test plan (build_plan), so check knows every cycle
number gen used. Requirements: docs/ai/contract-drafts/hil_plant.md, REQ-hil_plant-01..13.

Reference: psumodel BuckBoostPlant (exact matrix exponential per interval) with the
parameter values the codes decode to, fed the same gate stream delayed by the contract
latency: the DUT sample after rising edge m is compared with the reference state after
every stimulus clock up to m - 4. Two refinements of how it is driven (not of the model):
  - While a leg is in dead time it is stepped one clock at a time, so the body diode
    direction follows iL every clock instead of only at the start of the dead interval.
  - A body diode cannot carry reverse current: if iL would cross zero inside a dead clock
    it stops at 0, and at iL = 0 a dead leg only conducts if the diode that would conduct
    is forward driven, else iL stays 0. Without this the model's "iL > 0 false" branch
    ramps iL away from 0 during the very first dead time from reset (about 94 mA in
    REQ-01), which is the reference being wrong, not the DUT (contract: the body diode
    conducts in dead time; REQ-07 reads "the diode stops the current at zero").
"""
import bisect
import math
import pathlib
import random
import sys

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parents[2]
sys.path.insert(0, str(ROOT / "hil" / "model"))
sys.path.insert(0, str(HERE))

import plant_codes as pc  # noqa: E402
from psumodel.dpwm import period_segments  # noqa: E402
from psumodel.params import Plant, Timing  # noqa: E402
from psumodel.plant import ACTIVE, COMP, DEAD, BuckBoostPlant  # noqa: E402

TCLK = pc.TCLK
LAT = 4                     # contract latency: q on edge k first affects il/vc at edge k + 4
TIMING = Timing()           # 250 clocks per period (200 kHz), dead time 5 + 5 clocks
PERIOD = TIMING.period
MS = 50_000                 # clocks per ms
STRIDE = 23                 # sample every 23 clocks: ~10.9 per period, drifting phase
Q1, Q2, Q3, Q4 = 1, 2, 4, 8

BUCK_Q = {ACTIVE: Q1, COMP: Q2, DEAD: 0}
BOOST_Q = {ACTIVE: Q3, COMP: Q4, DEAD: 0}

# Error bound (contract "Reference for accuracy checks")
IL_ABS, IL_REL, VC_ABS, VC_REL = 0.050, 0.02, 0.050, 0.005


def leg_q(buck, boost):
    return BUCK_Q[buck] | BOOST_Q[boost]


def legs(q):
    """(buck, boost) leg states for gates q, None for a leg with both switches on."""
    buck = {Q1: ACTIVE, Q2: COMP, 0: DEAD}.get(q & 3)
    boost = {Q3: ACTIVE, Q4: COMP, 0: DEAD}.get(q & 12)
    return buck, boost


# --- stimulus -------------------------------------------------------------------------

class Stim:
    """Rows of constant inputs: (start, n, rst, run, q, params, stride)."""

    def __init__(self):
        self.rows = []
        self.cyc = 0
        self.par = pc.param_codes(0.0, math.inf)

    def add(self, n, q=0, rst=0, run=1, stride=STRIDE, par=None):
        if par is not None:
            self.par = par
        start = self.cyc
        if n > 0:
            self.rows.append((start, n, rst, run, q, self.par, stride))
            self.cyc += n
        return start

    def reset(self, par):
        """One rst clock (checked by REQ-11), rst held 10 more clocks with the gates off to
        flush any gate pipeline, then 8 all-off clocks. Returns (rst cycle, test start c0)."""
        r = self.add(1, rst=1, stride=1, par=par)
        self.add(10, rst=1, stride=1)
        c0 = self.add(8, stride=1)
        return r, c0

    def pwm(self, d1, d2, periods, stride=STRIDE):
        """Open-loop gate stream from psumodel.dpwm.period_segments (duties in clocks)."""
        segs = [(hi - lo, leg_q(a, b)) for lo, hi, a, b in period_segments(d1, d2, TIMING)]
        for _ in range(periods):
            for n, q in segs:
                self.add(n, q=q, stride=stride)

    def write(self, path):
        with open(path, "w") as f:
            for _, n, rst, run, q, par, stride in self.rows:
                f.write(" ".join(str(v) for v in (n, rst, run, q, *par, stride)) + "\n")


def duty(d):
    return int(round(d * PERIOD))


def build_plan():
    """All tests in one stimulus stream. Returns (Stim, {test name: info dict})."""
    st = Stim()
    t = {}
    resets = []         # (label, rst cycle, quiet_until or None) for REQ-11

    # REQ-06 latency: vin 10 V, all off, then Q1+Q4 from edge k.
    r, c0 = st.reset(pc.param_codes(10.0, 6.0))
    st.add(12, stride=1)
    k = st.add(30, q=Q1 | Q4, stride=1)
    st.add(20, stride=1)
    t["06"] = dict(c0=c0, k=k)

    # REQ-08 shoot-through flags, one leg at a time.
    r, c0 = st.reset(pc.param_codes(12.0, 10.0))
    resets.append(("after REQ-06", r, None))
    st.add(20, stride=1)
    k0 = st.add(1, q=Q1 | Q2, stride=1)
    st.add(40, stride=1)
    st.pwm(duty(0.6), 0, 2, stride=1)
    e0 = st.cyc
    r, c1 = st.reset(pc.param_codes(12.0, 10.0))
    resets.append(("shoot(0) set", r, None))
    st.add(20, stride=1)
    k1 = st.add(1, q=Q3 | Q4, stride=1)
    st.add(40, stride=1)
    st.pwm(duty(0.9), duty(0.4), 2, stride=1)
    e1 = st.cyc
    t["08"] = dict(c0=c0, k0=k0, e0=e0, c1=c1, k1=k1, e1=e1)

    # REQ-09 saturation: vin 60 V, Q1+Q3 (inductor across Vin), then all off (sat sticky).
    r, c0 = st.reset(pc.param_codes(60.0, 10.0))
    resets.append(("shoot(1) set", r, None))
    k = st.add(3000, q=Q1 | Q3, stride=1)
    off = st.add(500, stride=1)
    r9 = st.add(1, rst=1, stride=1)          # lone one-clock reset, then rst low
    st.add(20, stride=1)
    resets.append(("sat set, gates off", r9, r9 + 20))
    t["09"] = dict(c0=c0, k=k, off=off, r=r9)

    # REQ-12 i_load not applied while vc <= 0: all gates off, i_load 1 A.
    r, c0 = st.reset(pc.param_codes(12.0, 10.0, i_load=1.0))
    st.add(5000, stride=1)
    st.add(20000, stride=STRIDE)
    t["12"] = dict(c0=c0, end=st.cyc)

    # REQ-01..05: open-loop tracking over 4 ms from reset (8-clock lead-in, one spare period).
    def tracking(name, par, d1, d2, label):
        r, c0 = st.reset(par)
        resets.append((label, r, None))
        st.pwm(d1, d2, 10, stride=1)             # every clock: lets check_12_13 find output lags
        st.pwm(d1, d2, 791)                      # one extra period so samples span >= 4 ms
        t[name] = dict(c0=c0, end=st.cyc)
        return c0

    tracking("01", pc.param_codes(20.0, 6.0), duty(0.6), 0, "after REQ-12")
    tracking("02", pc.param_codes(5.0, 10.0), PERIOD, duty(0.5), "REQ-01 running (4 ms)")
    tracking("03", pc.param_codes(12.0, 12.0), duty(0.9), duty(0.4), "REQ-02 running")
    tracking("04", pc.param_codes(20.0, math.inf), duty(0.3), 0, "REQ-03 running")

    # REQ-05 load steps: i_load 0 -> 1.5 A at 2 ms, back to 0 at 3 ms (period boundaries).
    r, c0 = st.reset(pc.param_codes(15.0, 10.0))
    resets.append(("REQ-04 running", r, None))
    st.pwm(duty(0.5), 0, 400)
    s_on = st.cyc
    st.par = pc.param_codes(15.0, 10.0, i_load=1.5)
    st.pwm(duty(0.5), 0, 200)
    s_off = st.cyc
    st.par = pc.param_codes(15.0, 10.0)
    st.pwm(duty(0.5), 0, 201)
    t["05"] = dict(c0=c0, end=st.cyc, steps=(s_on, s_off))

    # REQ-07 discontinuous conduction: REQ-01 for 2 ms, then all gates off for 2 ms.
    r, c0 = st.reset(pc.param_codes(20.0, 6.0))
    resets.append(("REQ-05 running", r, None))
    st.pwm(duty(0.6), 0, 400)
    off = st.add(2 * MS, stride=1)
    t["07"] = dict(c0=c0, off=off, end=st.cyc)

    # REQ-10 freeze: the REQ-01 stream frozen for 400 clocks in the middle of an ACTIVE
    # (Q1+Q4) stretch, at phase 80 of period 101, with random q and parameters while frozen.
    # A twin run of the same stream without the freeze follows; after run returns to 1 the
    # frozen run must continue bit-exactly like the twin (shifted by the freeze length).
    # Q1+Q4 on both sides of the freeze keeps this independent of the run/q pipeline delay.
    par = pc.param_codes(20.0, 6.0)
    segs = period_segments(duty(0.6), 0, TIMING)    # (0,5,D,C) (5,150,A,C) (150,155,D,C) ...
    rng = random.Random(10)

    def freeze_run(label, freeze):
        r, c0 = st.reset(par)
        resets.append((label, r, None))
        st.pwm(duty(0.6), 0, 100)
        st.add(5, q=Q4)
        st.add(55, q=Q1 | Q4)                    # phase 5..60
        st.add(20, q=Q1 | Q4, stride=1)          # phase 60..80
        f = st.cyc
        if freeze:
            st.add(10, q=Q1 | Q4, run=0, stride=1)
            while st.cyc < f + 390:
                n = min(rng.randint(1, 20), f + 390 - st.cyc)
                rpar = (pc.encode("vin", rng.uniform(0, 60)), pc.encode("v_d", rng.uniform(0, 1)),
                        rng.randint(1000, 60000), rng.randint(1000, 60000), rng.randint(0, 20000),
                        rng.randint(0, 5000), pc.encode("g_load", rng.uniform(0, 1)),
                        pc.encode("i_load", rng.uniform(-2, 2)))
                st.add(n, q=rng.randrange(16), run=0, stride=1, par=rpar)
            st.add(10, q=Q1 | Q4, run=0, stride=1, par=par)
        rs = st.add(70, q=Q1 | Q4, stride=1)     # run = 1 again: phase 80..150
        for lo, hi, a, b in segs[2:]:
            st.add(hi - lo, q=leg_q(a, b), stride=1)
        st.pwm(duty(0.6), 0, 8, stride=1)
        stop = st.cyc
        st.pwm(duty(0.6), 0, 92)
        return dict(c0=c0, f=f, r=rs, cmp_end=stop, end=st.cyc)

    t["10"] = freeze_run("REQ-07 DCM", True)
    t["10"]["twin"] = freeze_run("REQ-10 resumed", False)

    r, _ = st.reset(par)
    resets.append(("REQ-10 twin running", r, None))
    st.add(20, stride=1)
    t["11"] = dict(resets=resets)
    return st, t


# --- reference ------------------------------------------------------------------------

class Reference:
    """psumodel BuckBoostPlant stepped through the stimulus with decoded parameter codes."""

    def __init__(self):
        self.plant = BuckBoostPlant()
        self.par = None

    def set_par(self, par):
        if par == self.par:
            return
        self.par = par
        d = pc.decode_params(par)
        self.plant.p = Plant(L=TCLK / d["k_l"], C=TCLK / d["k_c"], esr=d["esr"], rl=d["r_l"], vd=d["v_d"])
        self.vin, self.g, self.i_load = d["vin"], d["g_load"], d["i_load"]
        self.r_load = math.inf if self.g == 0 else 1.0 / self.g

    def _step(self, buck, boost, n):
        self.plant.step(buck, boost, self.vin, self.r_load, self.i_load, n, TCLK)

    def advance(self, q, n):
        buck, boost = legs(q)
        if buck is None or boost is None:
            raise ValueError(f"reference: shoot-through gates {q:04b} in a tracked stream")
        if buck != DEAD and boost != DEAD:
            self._step(buck, boost, n)
            return
        for _ in range(n):
            self._dead_clock(buck, boost)

    def _dead_clock(self, buck, boost):
        p = self.plant
        il0, vc0 = p.il, p.vc
        if il0 != 0.0:
            self._step(buck, boost, 1)
            if p.il * il0 < 0:      # diode would reverse inside the clock: current stops at 0
                p.il = 0.0
            return
        for sign in (1.0, -1.0):    # at iL = 0: does the diode of either direction conduct?
            p.il, p.vc = sign * 1e-30, vc0
            self._step(buck, boost, 1)
            if p.il * sign > 0:
                return
        # Both blocked: iL stays 0, the cap discharges into the load alone.
        a = math.exp(-self.g * TCLK / p.p.C)
        p.il = 0.0
        p.vc = vc0 * a - (self.i_load * TCLK / p.p.C if self.g == 0 else self.i_load * (1 - a) / self.g)


def ref_track(rows, c0, cycles):
    """{m: (il, vc)}: reference state after every run=1 clock in [c0, m - LAT]."""
    ref = Reference()
    targets = sorted(set(cycles))
    out, ti = {}, 0
    for start, n, rst, run, q, par, _ in rows:
        end = start + n
        if end <= c0:
            continue
        s = max(start, c0)
        while s < end:
            while ti < len(targets) and targets[ti] - LAT + 1 <= s:
                out[targets[ti]] = (ref.plant.il, ref.plant.vc)
                ti += 1
            if ti == len(targets):
                return out
            nxt = min(end, targets[ti] - LAT + 1)
            if run and not rst:
                ref.set_par(par)
                ref.advance(q, nxt - s)
            s = nxt
    for m in targets[ti:]:
        out[m] = (ref.plant.il, ref.plant.vc)
    return out


# --- dump and helpers -----------------------------------------------------------------

class Dump:
    """Sampled DUT outputs. X/Z values become NaN so every positive check on them fails."""

    def __init__(self, path):
        self.v = {}
        for line in open(path):
            tok = line.split()
            if len(tok) != 7:
                continue
            vals = []
            for x in tok[1:]:
                try:
                    vals.append(int(x))
                except ValueError:
                    vals.append(math.nan)
            self.v[int(tok[0])] = vals
        self.keys = sorted(self.v)

    def range(self, a, b):
        """Sampled cycles in [a, b)."""
        return self.keys[bisect.bisect_left(self.keys, a):bisect.bisect_left(self.keys, b)]

    def il(self, m):
        return self.v[m][0] * pc.lsb("il")

    def vc(self, m):
        return self.v[m][1] * pc.lsb("vc")

    def vout(self, m):
        return self.v[m][2] * pc.lsb("vout")

    def iout(self, m):
        return self.v[m][3] * pc.lsb("iout")

    def code(self, m, i):       # 0 il, 1 vc, 2 vout, 3 iout, 4 shoot, 5 sat
        return self.v[m][i]


class Rows:
    def __init__(self, rows):
        self.rows = rows
        self.starts = [r[0] for r in rows]

    def at(self, c):
        return self.rows[bisect.bisect_right(self.starts, c) - 1]


RESULTS = []


def report(name, ok, value, text):
    RESULTS.append(ok)
    print(f"@@CHECK REQ-hil_plant-{name} {'PASS' if ok else 'FAIL'} value={value:.6g} {text}")


def nan_inf(x):
    """NaN (X/Z on an output) counts as an infinite error."""
    return math.inf if x != x else x


def us(cycles):
    return cycles * TCLK * 1e6


# --- checks ---------------------------------------------------------------------------

def check_tracking(name, dump, rows, c0, end, min_ms=4.0):
    ms = dump.range(c0, end)
    ref = ref_track(rows.rows, c0, ms)
    w_il = w_vc = 0.0
    bad_il = bad_vc = 0
    worst = (-1.0, None, 0.0, 0.0)
    for m in ms:
        il_r, vc_r = ref[m]
        e_il, e_vc = nan_inf(abs(dump.il(m) - il_r)), nan_inf(abs(dump.vc(m) - vc_r))
        b_il, b_vc = IL_ABS + IL_REL * abs(il_r), VC_ABS + VC_REL * abs(vc_r)
        bad_il += not e_il <= b_il
        bad_vc += not e_vc <= b_vc
        w_il, w_vc = max(w_il, e_il), max(w_vc, e_vc)
        ratio = max(e_il / b_il, e_vc / b_vc)
        if ratio > worst[0]:
            worst = (ratio, m, il_r, vc_r)
    gaps = [b - a for a, b in zip(ms, ms[1:])]
    span_ms = (ms[-1] - c0) * TCLK * 1e3 if ms else 0.0
    dense = bool(ms) and max(gaps, default=PERIOD) <= PERIOD // 5 and span_ms >= min_ms
    _, m, il_r, vc_r = worst
    where = (f"worst at t={us(m - c0):.2f} us: il={dump.il(m):.4f} ref={il_r:.4f} A, "
             f"vc={dump.vc(m):.4f} ref={vc_r:.4f} V") if ms else "no samples"
    cover = f"{len(ms)} samples over {span_ms:.3f} ms, max gap {max(gaps, default=0)} clk"
    report(f"{name}.il", bad_il == 0 and dense, w_il * 1e3,
           f"max |il-il_ref| mA (bound 50 mA + 2 %); {bad_il} samples out of bound; {cover}; {where}")
    report(f"{name}.vc", bad_vc == 0 and dense, w_vc * 1e3,
           f"max |vc-vc_ref| mV (bound 50 mV + 0.5 %); {bad_vc} samples out of bound; {cover}")


def check_flags_quiet(dump, tests):
    """REQ-08/09: no shoot or sat flag anywhere in REQ-01..05 and 07."""
    for idx, label in ((4, "08.no_false_flag"), (5, "09.no_false_flag")):
        n_bad, first = 0, None
        for name in ("01", "02", "03", "04", "05", "07"):
            info = tests[name]
            for m in dump.range(info["c0"], info["end"]):
                if not dump.code(m, idx) == 0:
                    n_bad += 1
                    if first is None:
                        first = f"REQ-{name} t={us(m - info['c0']):.2f} us value {dump.code(m, idx)}"
        what = "shoot" if idx == 4 else "sat"
        report(label, n_bad == 0, n_bad, f"samples with {what} != 0 in REQ-01..05, 07" +
               (f"; first: {first}" if first else ""))


def check_06(dump, info):
    c0, k = info["c0"], info["k"]
    zero_ok = all(dump.code(m, 0) == 0 and dump.code(m, 1) == 0 for m in dump.range(c0, k + 4))
    first = next((m for m in dump.range(c0, k + 40) if not dump.code(m, 0) == 0), None)
    lat = (first - k) if first is not None else -1
    ok = zero_ok and lat == 4 and dump.code(k + 4, 0) > 0
    report("06.latency", ok, lat, f"clocks from q edge k to first il change (contract: exactly 4); "
           f"il/vc zero through k+3: {zero_ok}; il after k+4 = {dump.il(k + 4) * 1e3:.3f} mA")


def check_07(dump, info):
    off, end = info["off"], info["end"]
    ms = dump.range(off, end)
    m0 = next((m for m in ms if dump.code(m, 0) == 0), None)
    t_zero = us(m0 - off) if m0 is not None else math.inf
    report("07.il_zero_time", m0 is not None and t_zero <= 20.0, t_zero,
           f"us from gates off to il code 0 (limit 20 us); il at gates off {dump.il(off):.4f} A")
    if m0 is None:
        report("07.il_exact_zero", False, -1, "il never reached 0")
        report("07.vc_decay", False, -1, "il never reached 0")
        return
    nonzero = [m for m in dump.range(m0, end) if not dump.code(m, 0) == 0]
    negative = [m for m in ms if not dump.code(m, 0) >= 0]
    bad = nonzero or negative
    first = nonzero[0] if nonzero else (negative[0] if negative else None)
    report("07.il_exact_zero", not bad, len(nonzero) + len(negative),
           f"samples with il != 0 after it reached 0, or il < 0, while gates off ({len(ms)} clocks checked)" +
           (f"; first at {us(first - off):.2f} us after gates off: il code {dump.code(first, 0)}" if bad else ""))
    d = pc.decode_params(info["rows"].at(m0)[5])
    rc = (1.0 / d["g_load"]) * (TCLK / d["k_c"])
    vc0 = dump.vc(m0)
    worst, n_bad, w_m = 0.0, 0, m0
    for m in dump.range(m0, end):
        v_ref = vc0 * math.exp(-(m - m0) * TCLK / rc)
        e = abs(dump.vc(m) - v_ref)
        ok = e <= 0.020 + 0.01 * abs(v_ref)
        n_bad += not ok
        if not ok or e > worst:
            worst, w_m = nan_inf(e), m
    report("07.vc_decay", n_bad == 0, worst * 1e3,
           f"max |vc - vc0 exp(-t/RC)| mV (bound 20 mV + 1 %); vc0={vc0:.4f} V, RC={rc * 1e6:.1f} us; "
           f"{n_bad} samples out; worst at {us(w_m - m0):.1f} us: vc={dump.vc(w_m):.4f} V")


def check_08(dump, info):
    for leg, c0, k, e in ((0, info["c0"], info["k0"], info["e0"]), (1, info["c1"], info["k1"], info["e1"])):
        want = 1 << leg
        before_ok = all(dump.code(m, 4) == 0 for m in dump.range(c0, k))
        first = next((m for m in dump.range(k, e) if not dump.code(m, 4) == 0), None)
        delay = (first - k) if first is not None else -1
        # Literal reading: a 1-clock overlap must set the flag. The contract gives no flag
        # delay; we require it within the contract latency (4 clocks) and report it.
        after = dump.range(first, e) if first is not None else []
        sticky = bool(after) and all(dump.code(m, 4) == want for m in after)
        ok = before_ok and first is not None and delay <= LAT and dump.code(first, 4) == want and sticky
        report(f"08.leg{leg}", ok, delay,
               f"clocks from 1-clock Q{1 + 2 * leg}+Q{2 + 2 * leg} overlap to shoot={want:02b} "
               f"(set within {LAT}); clear before: {before_ok}; stays exactly {want:02b} for "
               f"{len(after)} clocks incl. 2 normal PWM periods: {sticky}")


def check_09(dump, info):
    k, off, r = info["k"], info["off"], info["r"]
    win = dump.range(k, off)
    il = [dump.code(m, 0) for m in win]
    il_max = max(il)
    m_max = win[il.index(il_max)]
    hold = all(dump.code(m, 0) == il_max for m in dump.range(m_max, off))
    nowrap = all(x >= 0 for x in il)
    top = pc.decode("il", il_max)
    m_sat = next((m for m in dump.range(k, r) if dump.code(m, 5) == 1), None)
    sat_sticky = m_sat is not None and all(dump.code(m, 5) == 1 for m in dump.range(m_sat, r))
    # "holds at its maximum": il stays at the +64 A range limit (within 1 mA) until rst.
    ok = hold and nowrap and top >= 64.0 - 1e-3
    report("09.il_hold", ok, top, f"A, il held while Q1+Q3 on (range limit 64 A); reached at "
           f"{us(m_max - k):.2f} us; constant after: {hold}; never negative: {nowrap}")
    report("09.sat", sat_sticky, us(m_sat - k) if m_sat is not None else -1,
           f"us from Q1+Q3 on to sat=1; sat stays 1 through {us(r - off):.0f} us gates-off until rst: {sat_sticky}")


def check_10(dump, info):
    f, r, tw = info["f"], info["r"], info["twin"]
    win = dump.range(f, r)
    d_hold = None
    for d in range(len(win)):
        held = dump.v[win[d]][:2]
        if all(dump.v[m][:2] == held for m in win[d:]):
            d_hold = d
            break
    # The contract gives a latency for q and parameters, not for run; we accept the hold
    # starting up to 4 clocks after run falls and report the number seen.
    ok = d_hold is not None and d_hold <= LAT and len(win) - d_hold > 300
    report("10.hold", ok, d_hold if d_hold is not None else -1,
           f"clocks after run=0 until il/vc are bit-exact constant (accept <= {LAT}); "
           f"held for {len(win) - (d_hold or 0)} clocks with random q and parameters")
    # Resume: from run = 1 + 2 * LAT on, il and vc follow the unfrozen twin. The contract
    # bounds only the hold ("exact hold"); for "integration continues from those values" we
    # require the twin within 1 mA / 1 mV (far below the error bound, so any jump or lost
    # state fails) and report how many clocks are not bit-exact.
    shift = r - tw["r"]
    ms = [m for m in dump.range(r + 2 * LAT, info["cmp_end"]) if m - shift in dump.v]
    pre = [m for m in dump.range(info["c0"], f) if m - info["c0"] + tw["c0"] in dump.v]
    diff_pre = [m for m in pre if not dump.v[m][:2] == dump.v[m - info["c0"] + tw["c0"]][:2]]
    e_il = max((nan_inf(abs(dump.il(m) - dump.il(m - shift))) for m in ms), default=math.inf)
    e_vc = max((nan_inf(abs(dump.vc(m) - dump.vc(m - shift))) for m in ms), default=math.inf)
    n_diff = sum(not dump.v[m][:2] == dump.v[m - shift][:2] for m in ms)
    ok = e_il <= 1e-3 and e_vc <= 1e-3 and not diff_pre
    report("10.resume", ok, e_il * 1e3,
           f"max |il - il_unfrozen| mA after resume (accept 1 mA), vc {e_vc * 1e3:.4f} mV (accept 1 mV), "
           f"over {len(ms)} clocks; not bit-exact on {n_diff} of them; before the freeze "
           f"{len(diff_pre)}/{len(pre)} differ")


def check_11(dump, info):
    worst, notes = 0, []
    ok_all = True
    for label, r, quiet in info["resets"]:
        clr = next((m - r + 1 for m in dump.range(r, r + 11)
                    if all(dump.code(m, i) == 0 for i in (0, 1, 4, 5))), None)
        ok = clr == 1
        if quiet is not None:
            ok = ok and all(all(dump.code(m, i) == 0 for i in (0, 1, 4, 5)) for m in dump.range(r, quiet + 1))
        pre = dump.v.get(r - 1)
        if not ok:
            notes.append(f"{label}: cleared after {clr} clocks (state before {pre})")
        ok_all = ok_all and ok
        worst = max(worst, clr if clr is not None else 99)
    report("11.reset", ok_all, worst, f"max clocks for one rst clock to clear il, vc, shoot, sat over "
           f"{len(info['resets'])} resets (limit 1)" + ("; " + "; ".join(notes) if notes else ""))


def iout_expected(vc, d):
    """Contract REQ-12: vc * g_load + i_load, i_load only while vc > 0."""
    return vc * d["g_load"] + (d["i_load"] if vc > 0 else 0.0)


def stable_params(rows, m):
    """Parameters at cycle m if unchanged over the last LAT + 1 clocks, else None."""
    p = rows.at(m)[5]
    return p if rows.at(m - LAT - 1)[5] == p else None


def output_lags(dump, rows, tests):
    """Diagnostic only (not judged): over the every-clock windows at the start of REQ-01..04,
    the max iout / vout error if the formula used il/vc from `lag` clocks earlier."""
    e_i, e_v = [0.0] * (LAT + 1), [0.0] * (LAT + 1)
    for name in ("01", "02", "03", "04"):
        c0 = tests[name]["c0"]
        for m in range(c0 + 2 * LAT, c0 + 10 * PERIOD):
            d = pc.decode_params(rows.at(m)[5])
            q = rows.at(m - LAT)[4]
            for lag in range(LAT + 1):
                vc, il = dump.vc(m - lag), dump.il(m - lag)
                io = iout_expected(vc, d)
                cond = bool(q & Q4) or (q & (Q3 | Q4) == 0 and il > 0)
                e_i[lag] = max(e_i[lag], nan_inf(abs(dump.iout(m) - io)))
                e_v[lag] = max(e_v[lag], nan_inf(abs(dump.vout(m) - (vc + d["esr"] * ((il - io) if cond else -io)))))
    fmt = lambda e, k: ", ".join(f"lag {i}: {x * k:.3f}" for i, x in enumerate(e))  # noqa: E731
    return f"diag iout vs vc from lag clocks earlier (mA) {fmt(e_i, 1e3)}", \
        f"diag vout vs il/vc from lag clocks earlier (mV) {fmt(e_v, 1e3)}"


def check_12_13(dump, rows, tests):
    w_i, n_i, bad_i, w_note = 0.0, 0, 0, ""
    w_v, n_v, bad_v, skip_v, wv_note = 0.0, 0, 0, 0, ""
    for name in ("01", "02", "03", "04", "05", "07", "12"):
        info = tests[name]
        end = info.get("end")
        for m in dump.range(info["c0"], end):
            par = stable_params(rows, m)
            if par is None:
                continue
            d = pc.decode_params(par)
            vc, il = dump.vc(m), dump.il(m)
            exp_i = iout_expected(vc, d)
            e = abs(dump.iout(m) - exp_i)
            n_i += 1
            if not e <= 1e-3 + 1e-3 * abs(exp_i):
                bad_i += 1
                if not w_note:
                    w_note = f"; first out at REQ-{name} t={us(m - info['c0']):.2f} us: iout={dump.iout(m):.5f} expected {exp_i:.5f} A"
            w_i = max(w_i, nan_inf(e))
            # REQ-13: Q4 or its diode conducts (Q4 on, or boost leg off with il > 0). The q
            # that applies to the sample is ambiguous by a clock or two (latency), so only
            # samples where q over cycles m-6..m-1 agree are checked strictly.
            cond = {bool(q & Q4) or (q & (Q3 | Q4) == 0 and il > 0)
                    for q in (rows.at(c)[4] for c in range(m - 6, m))}
            if len(cond) != 1:
                skip_v += 1
                continue
            i_cap = (il - exp_i) if cond.pop() else -exp_i
            exp_v = vc + d["esr"] * i_cap
            e = abs(dump.vout(m) - exp_v)
            n_v += 1
            if not e <= 2e-3:
                bad_v += 1
                if not wv_note:
                    wv_note = f"; first out at REQ-{name} t={us(m - info['c0']):.2f} us: vout={dump.vout(m):.5f} expected {exp_v:.5f} V"
            w_v = max(w_v, nan_inf(e))
    diag_i, diag_v = output_lags(dump, rows, tests)
    report("12.iout", bad_i == 0 and n_i > 0, w_i * 1e3,
           f"max |iout - (vc g_load + i_load)| mA (bound 1 mA + 0.1 %); {n_i} samples, {bad_i} out{w_note}; {diag_i}")
    info = tests["12"]
    ms = dump.range(info["c0"], info["end"])
    vmin = min(dump.vc(m) if dump.vc(m) == dump.vc(m) else -math.inf for m in ms)
    report("12.vc_min", vmin >= -1e-3, vmin * 1e3,
           f"min vc mV with all gates off and i_load = 1 A from reset (limit -1 mV), {len(ms)} samples")
    report("13.vout", bad_v == 0 and n_v > 0, w_v * 1e3,
           f"max |vout - (vc + esr i_cap)| mV (bound 2 mV); {n_v} samples, {bad_v} out, "
           f"{skip_v} skipped at boost-leg switching edges{wv_note}; {diag_v}")


def check(outdir):
    st, tests = build_plan()
    rows = Rows(st.rows)
    tests["07"]["rows"] = rows
    dump = Dump(outdir / "dump.txt")
    if not dump.keys or dump.keys[-1] < st.cyc - 1 - STRIDE:
        print(f"plant_tb: dump incomplete ({len(dump.keys)} samples, last cycle "
              f"{dump.keys[-1] if dump.keys else None}, stimulus has {st.cyc})")
        return 1
    for name in ("01", "02", "03", "04", "05"):
        check_tracking(name, dump, rows, tests[name]["c0"], tests[name]["end"])
    check_06(dump, tests["06"])
    check_07(dump, tests["07"])
    check_08(dump, tests["08"])
    check_flags_quiet(dump, tests)
    check_09(dump, tests["09"])
    check_10(dump, tests["10"])
    check_11(dump, tests["11"])
    check_12_13(dump, rows, tests)
    failed = RESULTS.count(False)
    print(f"plant_tb: {len(RESULTS) - failed}/{len(RESULTS)} checks passed")
    return 1 if failed else 0


def main(argv):
    if len(argv) != 3 or argv[1] not in ("gen", "check"):
        print(__doc__)
        return 2
    outdir = pathlib.Path(argv[2])
    if argv[1] == "gen":
        st, _ = build_plan()
        st.write(outdir / "stim.txt")
        print(f"plant_tb: {len(st.rows)} rows, {st.cyc} clocks ({st.cyc * TCLK * 1e3:.2f} ms)")
        return 0
    return check(outdir)


if __name__ == "__main__":
    sys.exit(main(sys.argv))
