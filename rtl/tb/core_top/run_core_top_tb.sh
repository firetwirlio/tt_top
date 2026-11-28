#!/usr/bin/env bash
# core_top contract testbench (docs/ai/contract-drafts/core_top.md rev 2026-11-25:
# REQ-core_top-01..06, 08, 11..14, 16). Compiles the digital core (every rtl/src/*/ VHDL file except
# the TT wrapper tt_um_cdbn_psu and dummy_counter, black box) and tb_core_top.sv, runs xsim.
# Outputs go to build/core_top_tb/. Prints @@CHECK lines (verif/runner protocol); exits non-zero
# on any FAIL, a tool error or a missing DUT. CORE_TOP_SRC overrides the rtl/src root.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
SRC="${CORE_TOP_SRC:-$ROOT/rtl/src}"
# CT_ONLY16=1 runs only the reset checks and REQ-core_top-16 (sim point rtl.core_top.thresholds).
PLUS=()
[ "${CT_ONLY16:-0}" = 1 ] && PLUS=(--testplusarg only16)
OUT="$ROOT/build/core_top_tb${CT_ONLY16:+_only16}"
rm -rf "$OUT"
mkdir -p "$OUT"
cd "$OUT"

shopt -s nullglob
if [ "$(echo "$SRC"/core_top/*.vhd)" = "" ]; then
    echo "@@CHECK core_top.dut_present FAIL value=0 no VHDL in $SRC/core_top"
    exit 1
fi
vhd=()
for d in "$SRC"/*/; do
    case "$(basename "$d")" in
        tt_um_cdbn_psu | dummy_counter) ;;
        *) vhd+=("$d"*.vhd) ;;
    esac
done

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
xvlog --sv --nolog "$ROOT/rtl/tb/core_top/tb_core_top.sv" >xvlog.out || { cat xvlog.out; exit 1; }
xelab --nolog -debug off tb_core_top -s tb_core_top >xelab.out || { cat xelab.out; exit 1; }
xsim --nolog tb_core_top -R "${PLUS[@]}" ${XSIM_ARGS:-} >xsim.out || { cat xsim.out; exit 1; }
grep -E "^tb:|ERROR|FATAL" xsim.out || true
grep "^@@CHECK" xsim.out
grep -q "^tb: done" xsim.out || { echo "run_core_top_tb: simulation did not finish" >&2; exit 1; }
! grep -q "^@@CHECK.* FAIL" xsim.out
