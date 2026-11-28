#!/usr/bin/env bash
# Run in the repository root. OUT optionally retains the generated simulator and build logs.
set -euo pipefail
bench=$(cd "$(dirname "$0")" && pwd)
out=${OUT:-$(mktemp -d)}
mkdir -p "$out"
files=(rtl/regmap/gen/regmap_pkg.vhd)
for block in sync2 spi_slave regfile dpwm gate_safety protect sar_if spi_master core_top; do
    files+=("rtl/src/$block/$block.vhd")
done
"${GHDL:-ghdl}" --synth --std=08 --out=verilog "${files[@]}" -e core_top > "$out/core.v"
"${GHDL:-ghdl}" --synth --std=08 --out=verilog hil/plant_rtl/buckboost_plant.vhd -e buckboost_plant > "$out/plant.v"
"${VERILATOR:-verilator}" --binary --timing -j 4 -Wno-fatal --top-module tb_boost_loop --Mdir "$out/obj" \
    "$out/core.v" "$out/plant.v" "$bench/tb_boost_loop.sv" > "$out/build.log" 2>&1
"${PYTHON:-python3}" "$bench/host.py" "$out/obj/Vtb_boost_loop"
# Qualify the nominal experimental profile with a reachable hardware OVP threshold.
"${PYTHON:-python3}" "$bench/../../qualify_boost.py" "$out/obj/Vtb_boost_loop" \
    --kp 12 --ki 4 --load-feedforward 175 --ovp-write 0xf70 --pause-line
