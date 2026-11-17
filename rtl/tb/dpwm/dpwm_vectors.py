#!/usr/bin/env python3
"""Expected-waveform vectors for REQ-dpwm-09, generated from the Python reference model.

    python3 rtl/tb/dpwm/dpwm_vectors.py <out_file> [count] [seed]

Uses hil/model/psumodel/dpwm.py (`dithered`, `leg_segments`) as the only source of truth for
the expected leg states, so the testbench does not reimplement the model. One line per random
setting:

    n d1 d2 dt_rise dt_fall dither_en  then, for period_index k = 0..15:
        a1s a1e c1s c1e a2s a2e c2s c2e

where [aXs, aXe) is the counter range in which leg X's active switch is on and [cXs, cXe) the
range in which its complementary switch is on (0 0 when never on). Leg 1 is the buck leg
(Q1 active, Q2 complementary) from d1, leg 2 the boost leg (Q3 active, Q4 complementary) from d2.
The testbench picks the row with the period_index the DUT reports for that period.
"""
import pathlib
import random
import sys

ROOT = pathlib.Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "hil" / "model"))

try:
    from psumodel.dpwm import dithered, leg_segments  # noqa: E402
    from psumodel.plant import ACTIVE, COMP  # noqa: E402
except ImportError as e:  # model missing: the TB reports REQ-dpwm-09 as FAIL
    sys.exit(f"dpwm_vectors: cannot import hil/model/psumodel ({e})")


def intervals(segs, state):
    """(start, end) of the single segment in `state`, or (0, 0) if the switch never turns on."""
    found = [(s, e) for s, e, st in segs if st == state]
    if len(found) > 1:
        sys.exit(f"dpwm_vectors: model gave {len(found)} {state} segments in one period: {segs}")
    return found[0] if found else (0, 0)


def random_setting(rng):
    # Mostly short periods to keep the sim fast; some long ones.
    n = rng.randint(8, 128) if rng.random() < 0.9 else rng.randint(129, 400)
    dt_max = 7 if rng.random() < 0.6 else 31
    dt_rise, dt_fall = rng.randint(0, dt_max), rng.randint(0, dt_max)

    def duty():
        r = rng.random()
        if r < 0.08:
            integer = 0
        elif r < 0.16:
            integer = rng.randint(n, min(n + 3, 1023))
        else:
            integer = rng.randint(1, n - 1)
        return (integer << 4) | rng.randint(0, 15)

    return n, duty(), duty(), dt_rise, dt_fall, rng.randint(0, 1)


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    out = pathlib.Path(sys.argv[1])
    count = int(sys.argv[2]) if len(sys.argv) > 2 else 1000
    seed = int(sys.argv[3]) if len(sys.argv) > 3 else 9
    rng = random.Random(seed)
    lines = []
    for _ in range(count):
        n, d1, d2, dtr, dtf, den = random_setting(rng)
        row = [n, d1, d2, dtr, dtf, den]
        for k in range(16):
            for duty in (d1, d2):
                segs = leg_segments(dithered(duty, k, bool(den)), n, dtr, dtf)
                row += [*intervals(segs, ACTIVE), *intervals(segs, COMP)]
        lines.append(" ".join(str(v) for v in row))
    out.write_text("\n".join(lines) + "\n")
    print(f"dpwm_vectors: wrote {count} settings to {out}")


if __name__ == "__main__":
    main()
