#!/usr/bin/env bash
# regfile contract testbench (REQ-regfile-01..10, 12; rev 2026-11-25): compile the DUT (every
# rtl/src/regfile/*.vhd, black box) and tb_regfile.sv, run xsim. Outputs go to
# build/regfile_tb/. Prints @@CHECK lines (verif/runner protocol); exits non-zero on any FAIL,
# a tool error or a missing DUT. REGFILE_SRC overrides the DUT source directory (mutation runs).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
SRC="${REGFILE_SRC:-$ROOT/rtl/src/regfile}"
OUT="$ROOT/build/regfile_tb"
rm -rf "$OUT"
mkdir -p "$OUT"
cd "$OUT"

# The bench's register table and port bindings are generated from regmap.yaml; stale = fail.
python3 "$ROOT/rtl/tb/regfile/regfile_table.py" --check

shopt -s nullglob
vhd=("$SRC"/*.vhd)
if [ "${#vhd[@]}" -eq 0 ]; then
    echo "@@CHECK regfile.dut_present FAIL value=0 no VHDL in $SRC"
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
xvlog --sv --nolog "$ROOT/rtl/tb/regfile/tb_regfile.sv" >xvlog.out || { cat xvlog.out; exit 1; }
xelab --nolog -debug off tb_regfile -s tb_regfile >xelab.out || { cat xelab.out; exit 1; }
xsim --nolog tb_regfile -R >xsim.out || { cat xsim.out; exit 1; }
grep -E "^tb:|ERROR|FATAL" xsim.out || true
grep "^@@CHECK" xsim.out
grep -q "^tb: done" xsim.out || { echo "run_regfile_tb: simulation did not finish" >&2; exit 1; }
! grep -q "^@@CHECK.* FAIL" xsim.out
