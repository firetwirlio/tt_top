#!/usr/bin/env bash
# gate_safety contract testbench (REQ-gate_safety-01..12): compile the DUT (every
# rtl/src/gate_safety/*.vhd, black box) and tb_gate_safety.sv, run xsim. Outputs go to
# build/gate_safety_tb/. Prints @@CHECK lines (verif/runner protocol); exits non-zero on any FAIL,
# a tool error or a missing DUT. GATE_SAFETY_SRC overrides the DUT source directory (mutation runs).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
SRC="${GATE_SAFETY_SRC:-$ROOT/rtl/src/gate_safety}"
OUT="$ROOT/build/gate_safety_tb"
rm -rf "$OUT"
mkdir -p "$OUT"
cd "$OUT"

shopt -s nullglob
vhd=("$SRC"/*.vhd)
if [ "${#vhd[@]}" -eq 0 ]; then
    echo "@@CHECK gate_safety.dut_present FAIL value=0 no VHDL in $SRC"
    exit 1
fi

xvhdl --2008 --nolog "$ROOT/rtl/regmap/gen/regmap_pkg.vhd" >xvhdl.out || { cat xvhdl.out; exit 1; }
# Shared leaf modules the DUT may instantiate (the 2-FF synchronizer).
deps=("$ROOT"/rtl/src/sync2/*.vhd)
# Analyze the DUT files until nothing new succeeds, so file order doesn't matter.
pending=("${deps[@]}" "${vhd[@]}")
while [ "${#pending[@]}" -gt 0 ]; do
    left=()
    for f in "${pending[@]}"; do
        xvhdl --2008 --nolog "$f" >>xvhdl.out 2>&1 || left+=("$f")
    done
    [ "${#left[@]}" -eq "${#pending[@]}" ] && { cat xvhdl.out; exit 1; }
    pending=("${left[@]}")
done
xvlog --sv --nolog "$ROOT/rtl/tb/gate_safety/tb_gate_safety.sv" >xvlog.out || { cat xvlog.out; exit 1; }
xelab --nolog -debug off tb_gate_safety -s tb_gate_safety >xelab.out || { cat xelab.out; exit 1; }
xsim --nolog tb_gate_safety -R >xsim.out || { cat xsim.out; exit 1; }
grep -E "^tb:|ERROR|FATAL" xsim.out || true
grep "^@@CHECK" xsim.out
grep -q "^tb: done" xsim.out || { echo "run_gate_safety_tb: simulation did not finish" >&2; exit 1; }
! grep -q "^@@CHECK.* FAIL" xsim.out
