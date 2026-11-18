#!/usr/bin/env bash
# cv_cc contract testbench (REQ-cv_cc-01, 02, 03, 05, 06, 07; CV-only rev 11-18): generate the
# REQ-02 golden vectors from hil/model (cv_cc_vectors.py), compile the DUT (every
# rtl/src/cv_cc/*.vhd, black box, plus the regmap package) and tb_cv_cc.sv, run xsim. Outputs go
# to build/cv_cc_tb/.
# Prints @@CHECK lines (verif/runner protocol); exits non-zero on any FAIL, a tool error or a
# missing DUT. CV_CC_SRC overrides the DUT source directory (mutation runs).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
SRC="${CV_CC_SRC:-$ROOT/rtl/src/cv_cc}"
OUT="$ROOT/build/cv_cc_tb"
rm -rf "$OUT"
mkdir -p "$OUT"
cd "$OUT"

shopt -s nullglob
vhd=("$SRC"/*.vhd)
if [ "${#vhd[@]}" -eq 0 ]; then
    echo "@@CHECK cv_cc.dut_present FAIL value=0 no VHDL in $SRC"
    exit 1
fi

python3 "$ROOT/rtl/tb/cv_cc/cv_cc_vectors.py" "$OUT/cv_cc_vectors.txt" 20 2000 18 7000 \
    || echo "run_cv_cc_tb: vector generation failed; REQ-cv_cc-02 will fail" >&2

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
xvlog --sv --nolog "$ROOT/rtl/tb/cv_cc/tb_cv_cc.sv" >xvlog.out || { cat xvlog.out; exit 1; }
xelab --nolog -debug off tb_cv_cc -s tb_cv_cc >xelab.out || { cat xelab.out; exit 1; }
xsim --nolog tb_cv_cc -R --testplusarg "vec=$OUT/cv_cc_vectors.txt" >xsim.out || { cat xsim.out; exit 1; }
grep -E "^tb:|ERROR|FATAL" xsim.out || true
grep "^@@CHECK" xsim.out
grep -q "^tb: done" xsim.out || { echo "run_cv_cc_tb: simulation did not finish" >&2; exit 1; }
! grep -q "^@@CHECK.* FAIL" xsim.out
