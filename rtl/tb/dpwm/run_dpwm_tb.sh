#!/usr/bin/env bash
# dpwm contract testbench (REQ-dpwm-01..09): generate the psumodel vectors, compile the DUT
# (every rtl/src/dpwm/*.vhd, black box) and tb_dpwm.sv, run xsim. Outputs go to build/dpwm_tb/.
# Prints @@CHECK lines (verif/runner protocol); exits non-zero on any FAIL, a tool error or a
# missing DUT. DPWM_SRC overrides the DUT source directory (mutation runs).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
SRC="${DPWM_SRC:-$ROOT/rtl/src/dpwm}"
OUT="$ROOT/build/dpwm_tb"
rm -rf "$OUT"
mkdir -p "$OUT"
cd "$OUT"

shopt -s nullglob
vhd=("$SRC"/*.vhd)
if [ "${#vhd[@]}" -eq 0 ]; then
    echo "@@CHECK dpwm.dut_present FAIL value=0 no VHDL in $SRC"
    exit 1
fi

python3 "$ROOT/rtl/tb/dpwm/dpwm_vectors.py" "$OUT/dpwm_vectors.txt" 1000 9 \
    || echo "run_dpwm_tb: vector generation failed; REQ-dpwm-09 will fail" >&2

xvhdl --2008 --nolog "$ROOT/rtl/regmap/gen/regmap_pkg.vhd" >xvhdl.out || { cat xvhdl.out; exit 1; }
# Analyze the DUT files until nothing new succeeds, so file order doesn't matter.
pending=("${vhd[@]}")
while [ "${#pending[@]}" -gt 0 ]; do
    left=()
    for f in "${pending[@]}"; do
        xvhdl --2008 --nolog "$f" >>xvhdl.out 2>&1 || left+=("$f")
    done
    [ "${#left[@]}" -eq "${#pending[@]}" ] && { cat xvhdl.out; exit 1; }
    pending=("${left[@]}")
done
# Exercise live sample-point changes separately from the static duty/dither vectors.
xvlog --sv --nolog "$ROOT/rtl/tb/dpwm/tb_sample_retime.sv" >sample-compile.out
xelab --nolog tb_sample_retime -s tb_sample_retime >>sample-compile.out
xsim --nolog tb_sample_retime -R >sample-run.out
grep '^@@CHECK dpwm.sample_point_boundary PASS' sample-run.out || { cat sample-run.out; exit 1; }

xvlog --sv --nolog "$ROOT/rtl/tb/dpwm/tb_dpwm.sv" >xvlog.out || { cat xvlog.out; exit 1; }
xelab --nolog -debug off tb_dpwm -s tb_dpwm >xelab.out || { cat xelab.out; exit 1; }
xsim --nolog tb_dpwm -R --testplusarg "vec=$OUT/dpwm_vectors.txt" >xsim.out || { cat xsim.out; exit 1; }
grep -E "^tb:|ERROR|FATAL" xsim.out || true
grep "^@@CHECK" xsim.out
grep -q "^tb: done" xsim.out || { echo "run_dpwm_tb: simulation did not finish" >&2; exit 1; }
! grep -q "^@@CHECK.* FAIL" xsim.out
