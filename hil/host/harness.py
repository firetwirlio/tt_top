"""HIL harness scenarios, reference and scoring (fpga/hil/hil_core.vhd register map).

A scenario is an open-loop gate pattern (from the harness gate generator) plus plant
parameters. The same register-write sequence drives the board (over hil/host/link.py) and
the xsim testbench (fpga/hil/tb), and both traces are scored against the psumodel plant
driven by the same gate stream, with the hil_plant contract error bound.
"""
import math
import pathlib
import sys
from dataclasses import dataclass

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "hil" / "model"))
sys.path.insert(0, str(ROOT / "hil" / "plant_rtl" / "tb"))

import plant_tb as ptb  # noqa: E402
from psumodel.dpwm import leg_segments  # noqa: E402

TCLK = 20e-9
ID = 0x48494C01

# registers
R_ID, R_CTRL, R_START, R_STATUS, R_TIME = 0x00, 0x01, 0x02, 0x03, 0x04
R_PARAM = 0x08                     # vin, v_d, k_l, k_c, r_l, esr, g_load, i_load
R_STEP_ILOAD, R_STEP_ON, R_STEP_OFF = 0x10, 0x11, 0x12
R_PERIOD, R_DUTY_BUCK, R_DUTY_BOOST, R_DEAD = 0x18, 0x19, 0x1A, 0x1B
R_SNAP = 0x20
R_DECIM, R_DEPTH, R_RDPTR, R_TRDATA = 0x28, 0x29, 0x2A, 0x2B
CTRL_RUN, CTRL_GEN = 1, 2
STATUS_SHOOT0, STATUS_SHOOT1, STATUS_SAT, STATUS_FULL = 1, 2, 4, 8

# plant port scaling (docs/ai/contract-drafts/hil_plant.md): (bits, fractional bits)
PORTS = {"vin": (27, 20), "v_d": (27, 20), "k_l": (18, 24), "k_c": (18, 24),
         "r_l": (18, 16), "esr": (18, 16), "g_load": (27, 20), "i_load": (27, 20)}
PARAMS = tuple(PORTS)

DEPTH = 4096
PERIOD = 250                       # 200 kHz
DEAD = 5
DECIM = 50                         # 5 samples per period, 4096 samples = 4.096 ms
TRACE_FRAC = 9                     # trace LSB 2^-9 (top 16 of the 27-bit codes)

# Clocks from TIME to the plant state a trace sample shows: sample k = state after
# k * DECIM - LATENCY gate clocks (generator register + plant input latency of 4).
LATENCY = 5

# hil_plant contract error bound
IL_ABS, IL_REL, VC_ABS, VC_REL = 0.050, 0.02, 0.050, 0.005


def encode(name, value):
    bits, frac = PORTS[name]
    code = int(round(value * 2 ** frac))
    if not -(1 << (bits - 1)) <= code < (1 << (bits - 1)):
        raise ValueError(f"{name} = {value} does not fit")
    return code


def decode(name, code):
    return code / 2 ** PORTS[name][1]


@dataclass(frozen=True)
class Scenario:
    name: str
    vin: float
    r_load: float                  # ohm, inf = no resistive load
    duty_buck: int                 # Q1 on-count, 0..PERIOD
    duty_boost: int                # Q3 on-count, 0..PERIOD
    i_load: float = 0.0
    step_iload: float = 0.0        # i_load between step_on and step_off (clocks of TIME)
    step_on: int = 0
    step_off: int = 0
    L: float = 22e-6
    C: float = 47e-6
    rl: float = 0.030
    esr: float = 0.010
    vd: float = 0.7

    def codes(self):
        g = 0.0 if math.isinf(self.r_load) else 1.0 / self.r_load
        return {"vin": encode("vin", self.vin), "v_d": encode("v_d", self.vd),
                "k_l": encode("k_l", TCLK / self.L), "k_c": encode("k_c", TCLK / self.C),
                "r_l": encode("r_l", self.rl), "esr": encode("esr", self.esr),
                "g_load": encode("g_load", g), "i_load": encode("i_load", self.i_load)}


MS = 50_000                        # clocks per ms

# Open-loop scenarios of the hil_plant contract (REQ-01..05), on the board.
SCENARIOS = [
    Scenario("buck", vin=20.0, r_load=6.0, duty_buck=150, duty_boost=0),
    Scenario("boost", vin=5.0, r_load=10.0, duty_buck=PERIOD, duty_boost=125),
    Scenario("buckboost", vin=12.0, r_load=12.0, duty_buck=225, duty_boost=100),
    Scenario("reversing", vin=20.0, r_load=math.inf, duty_buck=75, duty_boost=0),
    Scenario("loadstep", vin=15.0, r_load=10.0, duty_buck=125, duty_boost=0,
             step_iload=1.5, step_on=2 * MS, step_off=3 * MS),
]


def writes(s):
    """Register writes that set up and start a scenario (RUN last, after START)."""
    w = [(R_CTRL, 0)]
    codes = s.codes()
    w += [(R_PARAM + i, codes[n] & 0xFFFF_FFFF) for i, n in enumerate(PARAMS)]
    w += [(R_STEP_ILOAD, encode("i_load", s.step_iload) & 0xFFFF_FFFF),
          (R_STEP_ON, s.step_on), (R_STEP_OFF, s.step_off),
          (R_PERIOD, PERIOD), (R_DUTY_BUCK, s.duty_buck), (R_DUTY_BOOST, s.duty_boost),
          (R_DEAD, DEAD), (R_DECIM, DECIM), (R_START, 1), (R_CTRL, CTRL_RUN | CTRL_GEN)]
    return w


def decode_trace(words):
    """[(il, vc)] in A / V from trace words (16-bit codes, truncated: add half an LSB)."""
    def s16(x):
        return x - 0x10000 if x & 0x8000 else x
    return [((s16(w >> 16) + 0.5) / 2 ** TRACE_FRAC, (s16(w & 0xFFFF) + 0.5) / 2 ** TRACE_FRAC)
            for w in words]


def reference(s, n_samples=DEPTH, latency=LATENCY):
    """[(il, vc)] of the psumodel plant at each trace sample, with the parameter values the
    codes represent and the generator's gate stream. Driven by the hil_plant testbench's
    Reference (dead time stepped per clock, body diodes stop the current at zero), so the
    harness and the plant contract share one reference."""
    codes = s.codes()
    base = tuple(codes[n] for n in PARAMS)
    stepped = base[:-1] + (encode("i_load", s.step_iload),)
    ref = ptb.Reference()

    buck = leg_segments(s.duty_buck, PERIOD, DEAD, DEAD)
    boost = leg_segments(s.duty_boost, PERIOD, DEAD, DEAD)
    cuts = sorted({b for seg in buck + boost for b in seg[:2]})

    def gates(t):
        ph = t % PERIOD
        bk, bo = (next(st for a, b, st in segs if a <= ph < b) for segs in (buck, boost))
        return ptb.BUCK_Q[bk] | ptb.BOOST_Q[bo]

    # Gate time g: the state after g clocks of the gate stream; sample k shows
    # g = k * DECIM - latency. The load step is placed at g = STEP_ON; on the board it
    # lands within a few clocks of that (the contract allows 4; ~3 uV here).
    end = (n_samples - 1) * DECIM
    events = set()
    for p0 in range(0, end + PERIOD, PERIOD):
        events.update(p0 + x for x in cuts)
    sample_g = [k * DECIM - latency for k in range(n_samples)]
    events.update(sample_g)
    events.update((s.step_on, s.step_off))
    events = sorted(e for e in events if 0 < e <= end)

    out = {}
    t = 0
    for e in events:
        ref.set_par(stepped if s.step_on <= t < s.step_off else base)
        ref.advance(gates(t), e - t)
        t = e
        out[t] = (ref.plant.il, ref.plant.vc)
    return [out[g] if g > 0 else (0.0, 0.0) for g in sample_g]


def score(s, trace, ref):
    """(il_ok, vc_ok, worst il excess, worst vc excess, max |il err|, max |vc err|)."""
    worst_il = worst_vc = -math.inf
    max_il = max_vc = 0.0
    for (il, vc), (il_r, vc_r) in zip(trace, ref):
        e_il, e_vc = abs(il - il_r), abs(vc - vc_r)
        max_il, max_vc = max(max_il, e_il), max(max_vc, e_vc)
        worst_il = max(worst_il, e_il - (IL_ABS + IL_REL * abs(il_r)))
        worst_vc = max(worst_vc, e_vc - (VC_ABS + VC_REL * abs(vc_r)))
    return worst_il <= 0, worst_vc <= 0, worst_il, worst_vc, max_il, max_vc


def check_lines(prefix, s, trace, status):
    """@@CHECK lines for one scenario's trace; returns (lines, all passed)."""
    ref = reference(s, len(trace))
    il_ok, vc_ok, _, _, max_il, max_vc = score(s, trace, ref)
    flags_ok = status & (STATUS_SHOOT0 | STATUS_SHOOT1 | STATUS_SAT) == 0
    full_ok = bool(status & STATUS_FULL) and len(trace) == DEPTH
    lines = [
        f"@@CHECK {prefix}.{s.name}.il {'PASS' if il_ok else 'FAIL'} value={max_il * 1e3:.2f} max |il err| mA",
        f"@@CHECK {prefix}.{s.name}.vc {'PASS' if vc_ok else 'FAIL'} value={max_vc * 1e3:.2f} max |vc err| mV",
        f"@@CHECK {prefix}.{s.name}.flags {'PASS' if flags_ok else 'FAIL'} value={status}",
        f"@@CHECK {prefix}.{s.name}.trace {'PASS' if full_ok else 'FAIL'} value={len(trace)}",
    ]
    return lines, il_ok and vc_ok and flags_ok and full_ok
