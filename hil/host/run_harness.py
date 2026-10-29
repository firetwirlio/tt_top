#!/usr/bin/env python3
"""Run the HIL harness scenarios (hil/host/harness.py) in xsim or on the SCU35, and score.

    run_harness.py sim-gen   <dir>    write <dir>/stim.txt for fpga/hil/tb/tb_hil_core.sv
    run_harness.py sim-check <dir>    score <dir>/dump.txt
    run_harness.py board [--sim <dir>] [--port P]
                                      run on the board over the UART link and score; with
                                      --sim, also require the board traces to equal the
                                      xsim traces bit for bit
Prints @@CHECK lines; exits 1 on any FAIL.
"""
import argparse
import pathlib
import sys
import time

import harness as h


def sim_gen(out):
    out = pathlib.Path(out)
    lines = []
    for s in h.SCENARIOS:
        lines += [f"W {a:02x} {v & 0xFFFFFFFF:08x}" for a, v in h.writes(s)]
        lines += ["WAITFULL", f"DUMP {s.name}"]
    (out / "stim.txt").write_text("\n".join(lines) + "\n")


def read_dump(path):
    """{name: (status, [words])} from a tb_hil_core dump."""
    runs, name = {}, None
    for line in pathlib.Path(path).read_text().splitlines():
        parts = line.split()
        if parts[0] == "SCN":
            name = parts[1]
            runs[name] = [0, []]
        elif parts[0] == "STATUS":
            runs[name][0] = int(parts[1], 16)
        else:
            runs[name][1].append(int(parts[0], 16))
    return {k: tuple(v) for k, v in runs.items()}


def latency_scan(s, trace):
    """Latency (clocks) with the smallest max il error, over 0..10."""
    best = None
    for lat in range(11):
        ref = h.reference(s, len(trace), latency=lat)
        err = max(abs(a[0] - b[0]) for a, b in zip(trace, ref))
        if best is None or err < best[1]:
            best = (lat, err)
    return best


def score_runs(prefix, runs, scan):
    ok = True
    for s in h.SCENARIOS:
        if s.name not in runs:
            print(f"@@CHECK {prefix}.{s.name}.trace FAIL value=0 missing")
            ok = False
            continue
        status, words = runs[s.name]
        lines, passed = h.check_lines(prefix, s, h.decode_trace(words), status)
        print("\n".join(lines))
        ok &= passed
        if scan:
            lat, err = latency_scan(s, h.decode_trace(words))
            good = lat == h.LATENCY
            print(f"@@CHECK {prefix}.{s.name}.latency {'PASS' if good else 'FAIL'} value={lat}"
                  f" best fit ({err * 1e3:.2f} mA), expected {h.LATENCY}")
            ok &= good
    return ok


def board(args):
    from link import Link

    runs = {}
    with Link(args.port) as link:
        ident = link.read(h.R_ID)
        print(f"@@CHECK hil.board.id {'PASS' if ident == h.ID else 'FAIL'} value={ident}")
        if ident != h.ID:
            return False
        for s in h.SCENARIOS:
            for a, v in h.writes(s):
                link.write(a, v)
            deadline = time.monotonic() + 1.0
            while not link.read(h.R_STATUS) & h.STATUS_FULL and time.monotonic() < deadline:
                time.sleep(0.005)
            status = link.read(h.R_STATUS)
            link.write(h.R_RDPTR, 0)
            t0 = time.monotonic()
            words = link.burst(h.R_TRDATA, link.read(h.R_DEPTH))
            print(f"{s.name}: status {status:#x}, {len(words)} samples read in "
                  f"{time.monotonic() - t0:.2f} s")
            runs[s.name] = (status, words)
        link.write(h.R_CTRL, 0)

    ok = score_runs("hil.board", runs, scan=False)
    if args.sim:
        sim = read_dump(pathlib.Path(args.sim) / "dump.txt")
        for s in h.SCENARIOS:
            same = s.name in sim and sim[s.name][1] == runs[s.name][1]
            diff = -1 if s.name not in sim else sum(
                a != b for a, b in zip(sim[s.name][1], runs[s.name][1]))
            print(f"@@CHECK hil.board.{s.name}.equals_sim {'PASS' if same else 'FAIL'} "
                  f"value={diff} differing samples")
            ok &= same
    return ok


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("sim-gen").add_argument("dir")
    sub.add_parser("sim-check").add_argument("dir")
    b = sub.add_parser("board")
    b.add_argument("--sim", help="xsim output dir to compare against")
    b.add_argument("--port")
    args = ap.parse_args()

    if args.cmd == "sim-gen":
        sim_gen(args.dir)
        return 0
    if args.cmd == "sim-check":
        ok = score_runs("hil.sim", read_dump(pathlib.Path(args.dir) / "dump.txt"), scan=True)
        return 0 if ok else 1
    return 0 if board(args) else 1


if __name__ == "__main__":
    sys.exit(main())
