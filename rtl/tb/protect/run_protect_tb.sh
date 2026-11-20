#!/usr/bin/env bash
# protect contract testbench (REQ-protect-01..07): compile the DUT (every
# rtl/src/protect/*.vhd, black box) and tb_protect.sv, run xsim. Outputs go to
# build/protect_tb/. Prints @@CHECK lines (verif/runner protocol); exits non-zero on any FAIL,
# a tool error or a missing DUT. PROTECT_SRC overrides the DUT source directory (mutation runs).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
SRC="${PROTECT_SRC:-$ROOT/rtl/src/protect}"
OUT="$ROOT/build/protect_tb"
rm -rf "$OUT"
mkdir -p "$OUT"
cd "$OUT"

shopt -s nullglob
vhd=("$SRC"/*.vhd)
if [ "${#vhd[@]}" -eq 0 ]; then
    echo "@@CHECK protect.dut_present FAIL value=0 no VHDL in $SRC"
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
xvlog --sv --nolog "$ROOT/rtl/tb/protect/tb_protect.sv" >xvlog.out || { cat xvlog.out; exit 1; }
xelab --nolog -debug off tb_protect -s tb_protect >xelab.out || { cat xelab.out; exit 1; }
xsim --nolog tb_protect -R >xsim.out || { cat xsim.out; exit 1; }
grep -E "^tb:|ERROR|FATAL" xsim.out || true
grep "^@@CHECK" xsim.out
grep -q "^tb: done" xsim.out || { echo "run_protect_tb: simulation did not finish" >&2; exit 1; }
! grep -q "^@@CHECK.* FAIL" xsim.out
