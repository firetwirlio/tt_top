#!/usr/bin/env bash
# sar_if contract testbench (REQ-sar_if-01..09, rev 11-18 handshake): compile the DUT (every
# rtl/src/sar_if/*.vhd, black box) and tb_sar_if.sv, run xsim once per generic set:
# CODE_XOR/SAR_TIMEOUT = 0x7F/64 (the defaults), 0x00/64 and 0xFF/54 (the minimum legal timeout).
# Outputs go to build/sar_if_tb/. Prints @@CHECK lines (verif/runner protocol); exits non-zero on
# any FAIL, a tool error or a missing DUT.
# SAR_IF_SRC overrides the DUT source directory (mutation runs). Shared helper blocks the DUT may
# instantiate (rtl/src/sync2/, the common 2-FF synchronizer) are compiled with it when present;
# SHARED_SRC overrides that list (space-separated directories).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
SRC="${SAR_IF_SRC:-$ROOT/rtl/src/sar_if}"
OUT="$ROOT/build/sar_if_tb"
rm -rf "$OUT"
mkdir -p "$OUT"
cd "$OUT"

shopt -s nullglob
vhd=("$SRC"/*.vhd)
if [ "${#vhd[@]}" -eq 0 ]; then
    echo "@@CHECK sar_if.dut_present FAIL value=0 no VHDL in $SRC"
    exit 1
fi
for d in ${SHARED_SRC:-$ROOT/rtl/src/sync2}; do
    vhd+=("$d"/*.vhd)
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
xvlog --sv --nolog "$ROOT/rtl/tb/sar_if/tb_sar_if.sv" >xvlog.out || { cat xvlog.out; exit 1; }

# run_cfg <name> [xelab args]: elaborate and run one generic set; non-zero on any failure.
run_cfg() {
    local name=$1
    shift
    xelab --nolog -debug off tb_sar_if -s "tb_sar_if_$name" "$@" >"xelab_$name.out" || { cat "xelab_$name.out"; return 1; }
    xsim --nolog "tb_sar_if_$name" -R >"xsim_$name.out" || { cat "xsim_$name.out"; return 1; }
    grep -E "^tb:|ERROR|FATAL" "xsim_$name.out" || true
    grep "^@@CHECK" "xsim_$name.out" || true
    grep -q "^tb: done" "xsim_$name.out" || { echo "run_sar_if_tb: simulation $name did not finish" >&2; return 1; }
    ! grep -q "^@@CHECK.* FAIL" "xsim_$name.out"
}
rc=0
run_cfg x7f_t64 || rc=1
run_cfg x00_t64 -generic_top "CODE_XOR=8'h00" || rc=1
run_cfg xff_t54 -generic_top "CODE_XOR=8'hFF" -generic_top SAR_TIMEOUT=54 || rc=1
exit "$rc"
