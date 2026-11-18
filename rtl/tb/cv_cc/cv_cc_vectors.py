#!/usr/bin/env python3
"""Golden vectors for REQ-cv_cc-02, generated from hil/model/psumodel/controller.py.

    python3 rtl/tb/cv_cc/cv_cc_vectors.py <out_file> [runs] [updates] [seed] [u_max]

The model still has its CC loop. It is disabled exactly as the contract's "Equivalent model
setup" says (docs/ai/contract-drafts/cv_cc.md, rev 11-18):
  Format(kp_shift=8, ki_shift=12, kd=0, int_limit=2*INT_LIMIT, u_max=U_MAX)
  v_gains = register values for buck/bb, shifted values (GAIN_BOOST) for boost
  i_gains = Gains(kp=1<<16, ki=0, kd=0) every mode, iset = 4095, step(adc_v, 0, mode)
  ss_rate = SS_RATE, one step per pair_valid
The script asserts the model never reports cc_active, so a CC-loop win can't hide in the
vectors. The testbench does not reimplement the model for REQ-02.

One line per update:
    start il vset kp_v ki_v gain_boost ss_rate mode adc_v pmode exp_u exp_ss_done
start = 1: drop run, load the registers, raise run before this update (fresh model).
pmode = mode value the TB drives from 1 clk after pair_valid until u_valid (0 = no change);
the contract samples mode at pair_valid, so it must not matter.
INT_LIMIT is constant within a run.
"""
import pathlib
import random
import sys

ROOT = pathlib.Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "hil" / "model"))

try:
    from psumodel.controller import CvCcController  # noqa: E402
    from psumodel.params import Controller, Format, Gains  # noqa: E402
except ImportError as e:  # model missing: the TB reports REQ-cv_cc-02 as FAIL
    sys.exit(f"cv_cc_vectors: cannot import hil/model/psumodel ({e})")

CC_OFF = Gains(kp=1 << 16, ki=0, kd=0)


def make_cfg(fmt, kpv, kiv, gb, ss):
    boost = Gains(kp=kpv << (gb & 3), ki=kiv >> ((gb >> 4) & 3), kd=0)
    plain = Gains(kp=kpv, ki=kiv, kd=0)
    return Controller(fmt=fmt, v_gains={1: plain, 2: plain, 3: boost},
                      i_gains={1: CC_OFF, 2: CC_OFF, 3: CC_OFF}, ss_rate=ss)


def clip12(x):
    return max(0, min(4095, x))


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    out = pathlib.Path(sys.argv[1])
    runs = int(sys.argv[2]) if len(sys.argv) > 2 else 20
    updates = int(sys.argv[3]) if len(sys.argv) > 3 else 2000
    seed = int(sys.argv[4]) if len(sys.argv) > 4 else 18
    u_max = int(sys.argv[5]) if len(sys.argv) > 5 else 7000
    rng = random.Random(seed)
    lines = []
    cov = dict(umax=0, zero=0, mid=0, vchg=0, boost=0, ss0=0)
    for r in range(runs):
        kpv = rng.randint(0, 255) if r % 3 == 0 else rng.randint(0, 48)
        kiv = rng.randint(0, 255) if r % 3 == 1 else rng.randint(0, 24)
        il = 3500 if r % 5 == 0 else 4095 if r % 5 == 1 else 0 if r % 5 == 2 else rng.randint(0, 4095)
        ss = 0 if r == 7 else 255 if r % 4 == 1 else rng.randint(1, 64)
        vs = rng.randint(0, 4095)
        md = rng.randint(1, 3)
        gb = rng.randint(0, 255)
        pol = r % 4
        if pol == 3:  # extremes: strong loop, full integrator range, both saturation ends
            kpv, il, vs = 255, 4095, 4095
        perturb = r % 3 == 1
        fmt = Format(kp_shift=8, ki_shift=12, int_limit=2 * il, u_max=u_max)
        ctl = CvCcController(make_cfg(fmt, kpv, kiv, gb, ss), vset=vs, iset=4095)
        av = rng.randint(0, 4095)
        for k in range(updates):
            if r % 4 != 0 and rng.randint(0, 9) == 0:
                md = rng.randint(1, 3)
            if (r % 2 == 1 and k == updates // 2) or (r % 4 == 2 and k % 250 == 249):
                vs = rng.randint(0, 4095)
                cov["vchg"] += 1
            if r % 6 == 5 and k % 400 == 399:
                kpv, kiv, gb = rng.randint(0, 64), rng.randint(0, 64), rng.randint(0, 255)
            ctl.vset = vs
            ctl.cfg = make_cfg(fmt, kpv, kiv, gb, ss)
            if pol == 0:
                av = rng.randint(0, 4095)
            elif pol == 1:
                av = clip12(av + rng.randint(-32, 32))
            elif pol == 2:  # crude first-order plant on u
                av = clip12(av + ((ctl.u * 4095 // u_max - av) >> 3) + rng.randint(-4, 4))
            else:
                av = 4095 if (k // 150) % 2 else 0
            pmode = rng.randint(1, 3) if perturb else 0
            u = ctl.step(av, 0, md)
            if ctl.cc_active:
                sys.exit(f"cv_cc_vectors: model CC loop won (run {r}, update {k}); "
                         "the contract's CC-disable setup does not hold")
            ssd = int(ctl.ss_done)
            cov["umax"] += u == u_max
            cov["zero"] += u == 0
            cov["mid"] += 0 < u < u_max
            cov["boost"] += md == 3
            cov["ss0"] += ss == 0
            lines.append(" ".join(str(v) for v in (int(k == 0), il, vs, kpv, kiv, gb, ss, md,
                                                    av, pmode, u, ssd)))
    out.write_text("\n".join(lines) + "\n")
    print(f"cv_cc_vectors: wrote {runs} x {updates} updates to {out}; coverage {cov}")


if __name__ == "__main__":
    main()
