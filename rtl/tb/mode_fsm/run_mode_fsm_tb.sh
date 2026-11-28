#!/usr/bin/env bash
# mode_fsm contract testbench (REQ-mode_fsm-01..07): compile the DUT (every rtl/src/mode_fsm/*.vhd,
# black box, plus the regmap package) and tb_mode_fsm.sv, run xsim. Outputs go to
# build/mode_fsm_tb/. Prints @@CHECK lines (verif/runner protocol); exits non-zero on any FAIL,
# a tool error or a missing DUT. MODE_FSM_SRC overrides the DUT source directory (mutation runs).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
SRC="${MODE_FSM_SRC:-$ROOT/rtl/src/mode_fsm}"
OUT="$ROOT/build/mode_fsm_tb"
rm -rf "$OUT"
mkdir -p "$OUT"
cd "$OUT"

shopt -s nullglob
vhd=("$SRC"/*.vhd)
if [ "${#vhd[@]}" -eq 0 ]; then
    echo "@@CHECK mode_fsm.dut_present FAIL value=0 no VHDL in $SRC"
    exit 1
fi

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
xvlog --sv --nolog "$ROOT/rtl/tb/mode_fsm/tb_mode_fsm.sv" >xvlog.out || { cat xvlog.out; exit 1; }
xelab --nolog -debug off tb_mode_fsm -s tb_mode_fsm >xelab.out || { cat xelab.out; exit 1; }
xsim --nolog tb_mode_fsm -R >xsim.out || { cat xsim.out; exit 1; }
grep -E "^tb:|ERROR|FATAL" xsim.out || true
grep "^@@CHECK" xsim.out
grep -q "^tb: done" xsim.out || { echo "run_mode_fsm_tb: simulation did not finish" >&2; exit 1; }
! grep -q "^@@CHECK.* FAIL" xsim.out
