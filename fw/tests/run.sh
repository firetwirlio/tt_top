#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
inputs=(rtl/regmap/gen/regmap_pkg.vhd)
for unit in sync2 spi_slave regfile dpwm gate_safety protect sar_if spi_master core_top; do
  inputs+=("rtl/src/$unit/$unit.vhd")
done
"${GHDL:-ghdl}" --synth --std=08 --out=verilog "${inputs[@]}" -e core_top > "$work/core.v"
"${VERILATOR:-verilator}" --cc --exe --build -j 2 --top-module core_top \
  --Mdir "$work/obj" -Wno-fatal "$work/core.v" "$PWD/fw/tests/supervisor.cpp" > "$work/build.log" 2>&1 ||
  { cat "$work/build.log"; exit 1; }
"$work/obj/Vcore_top"
