#!/usr/bin/env bash
# spi_slave contract testbench (REQ-spi_slave-01..09): compile the DUT (every
# rtl/src/spi_slave/*.vhd, black box) and tb_spi_slave.sv, run xsim. Outputs go to
# build/spi_slave_tb/. Prints @@CHECK lines (verif/runner protocol); exits non-zero on any FAIL,
# a tool error or a missing DUT. SPI_SLAVE_SRC overrides the DUT source directory (mutation runs).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
SRC="${SPI_SLAVE_SRC:-$ROOT/rtl/src/spi_slave}"
OUT="$ROOT/build/spi_slave_tb"
rm -rf "$OUT"
mkdir -p "$OUT"
cd "$OUT"

shopt -s nullglob
vhd=("$SRC"/*.vhd)
if [ "${#vhd[@]}" -eq 0 ]; then
    echo "@@CHECK spi_slave.dut_present FAIL value=0 no VHDL in $SRC"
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
xvlog --sv --nolog "$ROOT/rtl/tb/spi_slave/tb_spi_slave.sv" >xvlog.out || { cat xvlog.out; exit 1; }
xelab --nolog -debug off tb_spi_slave -s tb_spi_slave >xelab.out || { cat xelab.out; exit 1; }
xsim --nolog tb_spi_slave -R >xsim.out || { cat xsim.out; exit 1; }
grep -E "^tb:|ERROR|FATAL" xsim.out || true
grep "^@@CHECK" xsim.out
grep -q "^tb: done" xsim.out || { echo "run_spi_slave_tb: simulation did not finish" >&2; exit 1; }
! grep -q "^@@CHECK.* FAIL" xsim.out
