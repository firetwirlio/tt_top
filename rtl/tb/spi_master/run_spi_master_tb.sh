#!/usr/bin/env bash
# spi_master contract testbench (REQ-spi_master-01..06): compile the DUT (every rtl/src/spi_master/*.vhd, black box) and
# tb_spi_master.sv, run xsim once per DIV (3, the default, and 4). Outputs go to build/spi_master_tb/. Prints @@CHECK lines
# (verif/runner protocol); exits non-zero on any FAIL, a tool error or a missing DUT.
# SPI_MASTER_SRC overrides the DUT source directory (mutation runs). Shared helper blocks the DUT may
# instantiate (rtl/src/sync2/, the common 2-FF synchronizer) are compiled with it when present;
# SHARED_SRC overrides that list (space-separated directories).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
SRC="${SPI_MASTER_SRC:-$ROOT/rtl/src/spi_master}"
OUT="$ROOT/build/spi_master_tb"
rm -rf "$OUT"
mkdir -p "$OUT"
cd "$OUT"

shopt -s nullglob
vhd=("$SRC"/*.vhd)
if [ "${#vhd[@]}" -eq 0 ]; then
    echo "@@CHECK spi_master.dut_present FAIL value=0 no VHDL in $SRC"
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
xvlog --sv --nolog "$ROOT/rtl/tb/spi_master/tb_spi_master.sv" >xvlog.out || { cat xvlog.out; exit 1; }

# run_cfg <name> [xelab args]: elaborate and run one generic set; non-zero on any failure.
run_cfg() {
    local name=$1
    shift
    xelab --nolog -debug off tb_spi_master -s "tb_spi_master_$name" "$@" >"xelab_$name.out" || { cat "xelab_$name.out"; return 1; }
    xsim --nolog "tb_spi_master_$name" -R >"xsim_$name.out" || { cat "xsim_$name.out"; return 1; }
    grep -E "^tb:|ERROR|FATAL" "xsim_$name.out" || true
    grep "^@@CHECK" "xsim_$name.out" || true
    grep -q "^tb: done" "xsim_$name.out" || { echo "run_spi_master_tb: simulation $name did not finish" >&2; return 1; }
    ! grep -q "^@@CHECK.* FAIL" "xsim_$name.out"
}
rc=0
run_cfg div3 || rc=1
run_cfg div4 -generic_top DIV=4 || rc=1
exit "$rc"
