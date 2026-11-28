#!/usr/bin/env python3
"""First numbers from the Python reference model (plan-revA 11-01 gate, issue #4).

    python3 hil/model/first_numbers.py [--tune] [--out hil/model/reports]

Answers the plan's "HIL must answer" questions as far as a model can:
  E1  SAR bits x dither: limit cycle and steady-state error, per mode
  E2  Control latency (conversion time + MAC time): stability, per mode
  E3  PI vs PID in buck: load-step dip (is a D term needed?)
  E4  Firmware CC (silicon is CV-only): current hold and load-step reaction
  E5  Vin sweep 5 -> 20 -> 5 V at 12 V out: mode transitions
  E6  Fixed-point ranges: gain codes, integrator and output widths
Writes first-numbers.md and first-numbers.json.
"""
import argparse
import json
import pathlib
import sys
import time
from dataclasses import replace

import numpy as np

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from psumodel import gains  # noqa: E402
from psumodel.design import (MODES, OP_POINTS, STEP_AT, STEP_BACK, load_step_scenario,  # noqa: E402
                             metrics, tune)
from psumodel.firmware import FirmwareCc  # noqa: E402
from psumodel.params import Adc, Controller, Gains, Plant, Timing  # noqa: E402
from psumodel.sim import Scenario, Simulator  # noqa: E402

HERE = pathlib.Path(__file__).resolve().parent


def base_controller():
    """The silicon controller: CV-only (Controller.cv_only defaults to True). The I gains are
    only used by E4's legacy comparison row."""
    return Controller(v_gains=dict(gains.V_GAINS), i_gains=dict(gains.I_GAINS))


def run_op(ctrl, mode, adc=Adc(), timing=Timing()):
    op = OP_POINTS[mode]
    tr = Simulator(ctrl, adc=adc, timing=timing).run(load_step_scenario(op))
    return tr, metrics(tr, op, adc.v_fs / (1 << adc.bits))


def e1_bits_dither(ctrl):
    rows = []
    for mode in MODES:
        for bits in (6, 7, 8, 10, 12):
            for dither in (True, False):
                _, m = run_op(ctrl, mode, Adc(bits=bits), Timing(dither=dither))
                rows.append({"mode": mode, "bits": bits, "dither": dither, **m.as_row()})
    return rows


def e2_latency(ctrl):
    rows = []
    for mode in MODES:
        for sp, conv, compute in ((60, 13, 100), (125, 13, 100), (125, 50, 100), (125, 100, 250), (125, 13, 500)):
            adc = Adc(conv_clks=conv, sample_point=sp)
            ctrl_c = replace(ctrl, compute_clks=compute)
            delay = Simulator(ctrl_c, adc=adc).delay_periods()
            _, m = run_op(ctrl_c, mode, adc)
            rows.append({"mode": mode, "sample_point": sp, "conv_clks": conv, "compute_clks": compute,
                         "delay_periods": delay, **m.as_row()})
    return rows


def e3_pid(ctrl):
    rows = []
    # D on the CV loop only: a D term on the CC loop reacts to the load-current step, wins the
    # min-select and collapses the duty (seen in the first run: 10-15 V dips).
    for kp, ki, kd in ((16, 8, 0), (16, 8, 32), (32, 8, 64), (32, 16, 128), (64, 16, 255), (128, 32, 255)):
        g = dict(ctrl.v_gains, buck=Gains(kp, ki, kd))
        _, m = run_op(replace(ctrl, v_gains=g), "buck")
        rows.append({"kp": kp, "ki": ki, "kd": kd, **m.as_row()})
    return rows


E4_N, E4_ON, E4_OFF = 8000, 4000, 6000
E4_ILIM = 2.0


def _e4_run(ctrl, firmware=None, vset=12.0, r_heavy=3.0):
    """Buck 20 V in, VSET 12 V, limit 2 A. Load 12 ohm (1 A, CV) -> r_heavy -> 12 ohm."""
    s = Scenario(periods=E4_N, vin=20.0, vset=vset, iset=E4_ILIM, firmware=firmware,
                 r_load=lambda k: r_heavy if E4_ON <= k < E4_OFF else 12.0)
    return Simulator(ctrl).run(s)


def _e4_row(tr, label, lim=E4_ILIM, vfinal=6.0):
    on, off, ms = E4_ON, E4_OFF, tr.tsw * 1e3
    i, v = tr.iout, tr.vout
    over = np.nonzero(i[on:off] > 1.1 * lim)[0]
    end = i[off - 200:off]          # last 1 ms of the overload
    v_back = v[off + 1500:]
    return {
        "case": label,
        "i_peak": round(float(i[on:off].max()), 2),
        "t_10pct_ms": round(float((over[-1] + 1) * ms if len(over) else 0.0), 2),
        "i_min": round(float(i[on + 5:off].min()), 3),
        "i_end_mean": round(float(end.mean()), 3),
        "i_end_pp": round(float(np.ptp(end)), 3),
        "v_cc": round(float(v[off - 200:off].mean()), 2),
        "v_overshoot_on_release": round(float(v[off:].max() - 12.0), 3),
        "v_back_mean": round(float(v_back.mean()), 3),
    }


def e4_cc(ctrl):
    """Constant current in firmware (silicon is CV-only, D-20261118-area-cuts).

    Rows: firmware CC ("ratio" and "int" laws, polls every 5/10/20 periods); the CV loop's own
    response to an ideal VSET step 12 -> 6 V (the bound for any VSET-based CC); and the removed
    silicon CC loop (legacy cv_only = False) for comparison."""
    rows = []
    for law in ("ratio", "int"):
        for poll in (5, 10, 20):
            fw = FirmwareCc(ilim=E4_ILIM, poll=poll, law=law)
            rows.append(_e4_row(_e4_run(ctrl, fw), f"fw {law}, poll {poll}"))
    # Smaller overload, default firmware: 6 ohm (2 A) -> 4 ohm (3 A at 12 V; CC at 8 V).
    s = Scenario(periods=E4_N, vin=20.0, vset=12.0, firmware=FirmwareCc(ilim=E4_ILIM),
                 r_load=lambda k: 4.0 if E4_ON <= k < E4_OFF else 6.0)
    rows.append(_e4_row(Simulator(ctrl).run(s), "fw ratio, poll 10, 6 -> 4 ohm"))
    # Bound: the CV loop following an instant VSET write to 6 V into 3 ohm.
    bound = _e4_run(ctrl, vset=lambda k: 6.0 if E4_ON <= k < E4_OFF else 12.0)
    rows.append(_e4_row(bound, "bound: VSET 12 -> 6 V at the step"))
    legacy = replace(ctrl, cv_only=False)
    rows.append(_e4_row(_e4_run(legacy), "removed silicon CC (legacy)"))
    return rows


def e5_vin_sweep(ctrl):
    """Vout 12 V at 2 A while Vin ramps 20 -> 5 -> 20 V over 60 ms after settling."""
    settle, ramp = 3000, 6000
    n = settle + 2 * ramp

    def vin(k):
        if k < settle:
            return 20.0
        x = (k - settle) / ramp
        return 20.0 - 15.0 * x if x < 1 else 5.0 + 15.0 * (x - 1)

    tr = Simulator(ctrl).run(Scenario(periods=n, vin=vin, vset=12.0, r_load=6.0))
    seg = tr.vout[settle:]
    modes = tr.mode[settle:]
    changes = sum(1 for a, b in zip(modes, modes[1:]) if a != b)
    return {"max_err": round(float(np.abs(seg - 12.0).max()), 3),
            "rms_err": round(float(np.sqrt(np.mean((seg - 12.0) ** 2))), 4),
            "mode_changes": changes, "modes_seen": sorted(set(modes))}


def e6_ranges(ctrl, traces):
    f = ctrl.fmt
    codes = list(ctrl.v_gains.values())     # CV-only silicon: no I gains
    u_max = max(int(tr.u.max()) for tr in traces)
    return {
        "kp_shift": f.kp_shift, "ki_shift": f.ki_shift, "gain_bits": f.gain_bits,
        "max_kp": max(g.kp for g in codes), "max_ki": max(g.ki for g in codes),
        "all_gains_fit": all(0 <= k < (1 << f.gain_bits) for g in codes for k in (g.kp, g.ki, g.kd)),
        "u_max_seen": u_max, "u_bits": int(np.ceil(np.log2(f.u_max + 1))),
        "integrator_bits": int(np.ceil(np.log2(f.int_limit + 1))) + 1 + f.ki_shift,
        "error_bits": 13,
    }


def fmt_table(rows, cols):
    out = ["| " + " | ".join(cols) + " |", "|" + "---|" * len(cols)]
    for r in rows:
        out.append("| " + " | ".join(str(r.get(c, "")) for c in cols) + " |")
    return "\n".join(out)


def report(res, ctrl, elapsed):
    p, t = Plant(), Timing()
    e1, e2, e3 = res["e1"], res["e2"], res["e3"]
    stable_bits = {m: sorted({r["bits"] for r in e1 if r["mode"] == m and r["stable"] and r["dither"]})
                   for m in MODES}
    lines = [
        "# Python reference model: first numbers",
        "",
        f"Generated by `hil/model/first_numbers.py` in {elapsed:.0f} s. Model: switched 4-switch buck-boost "
        f"(L {p.L*1e6:.0f} uH, C {p.C*1e6:.0f} uF, ESR {p.esr*1e3:.0f} mohm, DCR+Ron {p.rl*1e3:.0f} mohm, "
        f"body diodes {p.vd} V), {t.fclk/1e6:.0f} MHz clock, {t.period} counts/period, dead time "
        f"{t.dt_rise}/{t.dt_fall} clk, CV-only fixed-point PI (cv_cc contract, 11-18). Load step 10 -> 90 % at "
        f"{STEP_AT*t.tsw*1e3:.0f} ms, back at {STEP_BACK*t.tsw*1e3:.0f} ms. Delay counts from the "
        "period the sample is taken in: 2 = the new duty applies one full period after the sample's period.",
        "",
        "Limits of the model: synchronous CCM only (no DCM), ideal sense front end, no switch "
        "losses beyond DCR + diode drops during dead time, ADC samples are instantaneous. Numbers "
        "are for planning and seeding HIL, not sign-off.",
        "",
        f"## Baseline gains (8-bit SAR, {Simulator(ctrl).delay_periods()}-period delay)",
        "",
        fmt_table([{"mode": m, "KP": g.kp, "KI": g.ki, "KD": g.kd} for m, g in ctrl.v_gains.items()],
                  ["mode", "KP", "KI", "KD"]),
        "",
        f"KP is applied as KP/2^{ctrl.fmt.kp_shift} u-LSB per code, KI as KI/2^{ctrl.fmt.ki_shift} per "
        "code per period; u-LSB = 1/16 count (the DUTY register's dither bit).",
        "",
        "## E1: SAR bits and dither",
        "",
        "Limit cycle = peak-peak of sampled Vout over 1.5 ms before the step; sse = mean error.",
        "",
        fmt_table(e1, ["mode", "bits", "dither", "stable", "lc_pp", "sse", "dip", "peak", "settle_ms"]),
        "",
        "Stable with dither, by mode: " + "; ".join(f"{m}: {stable_bits[m]}" for m in MODES) + ".",
        "",
        "## E2: control latency",
        "",
        "Delay = periods from sampling to the new duty taking effect.",
        "",
        fmt_table(e2, ["mode", "sample_point", "conv_clks", "compute_clks", "delay_periods", "stable", "lc_pp", "dip", "settle_ms"]),
        "",
        "## E3: PI vs PID in buck (20 -> 12 V, 0.3 -> 2.7 A step; D on the CV loop only)",
        "",
        fmt_table(e3, ["kp", "ki", "kd", "stable", "dip", "peak", "settle_ms", "lc_pp"]),
        "",
        "## E4: firmware CC (20 V in, VSET 12 V, limit 2 A, 12 ohm -> 3 ohm at 20 ms -> 12 ohm at 30 ms)",
        "",
        "Silicon is CV-only (D-20261118-area-cuts). Firmware reads the external 12-bit ADC every "
        "`poll` periods (value 2 periods old, VSET written 3 periods after the read) and lowers VSET "
        "(psumodel/firmware.py). t_10pct_ms = time after the step until Iout stays <= 1.1 x limit; "
        "i_end = the last 1 ms of the overload. The bound row is the CV loop alone following an "
        "instant VSET write to the CC voltage, so no VSET-based CC can settle faster. The last row is "
        "the removed silicon CC loop. The ext ADC full scale is 3 A, so the firmware sees at most 3 A "
        "during the 4 A transient.",
        "",
        fmt_table(res["e4"], list(res["e4"][0])),
        "",
        "## E5: Vin sweep 20 -> 5 -> 20 V at 12 V / 2 A (60 ms)",
        "",
        fmt_table([res["e5"]], list(res["e5"])),
        "",
        "## E6: fixed-point ranges",
        "",
        fmt_table([res["e6"]], list(res["e6"])),
        "",
    ]
    return "\n".join(lines)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--tune", action="store_true", help="re-run the gain search first (~2 min)")
    ap.add_argument("--out", type=pathlib.Path, default=HERE / "reports")
    args = ap.parse_args()

    t0 = time.time()
    ctrl = base_controller()
    if args.tune:
        ctrl, _ = tune(Controller(), log=print)
    res = {}
    for key, fn in (("e1", e1_bits_dither), ("e2", e2_latency), ("e3", e3_pid), ("e4", e4_cc), ("e5", e5_vin_sweep)):
        t1 = time.time()
        res[key] = fn(ctrl)
        print(f"{key}: {time.time() - t1:.0f} s")
    traces = [run_op(ctrl, m)[0] for m in MODES]
    res["e6"] = e6_ranges(ctrl, traces)
    res["gains"] = {m: g.__dict__ for m, g in ctrl.v_gains.items()}
    args.out.mkdir(parents=True, exist_ok=True)
    (args.out / "first-numbers.json").write_text(json.dumps(res, indent=1, default=str) + "\n")
    (args.out / "first-numbers.md").write_text(report(res, ctrl, time.time() - t0))
    print(f"wrote {args.out}/first-numbers.md ({time.time() - t0:.0f} s)")


if __name__ == "__main__":
    main()
