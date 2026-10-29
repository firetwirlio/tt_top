#!/usr/bin/env bash
# hil_plant contract testbench: generate stimulus, simulate buckboost_plant (black box) in
# xsim, check against the contract. Run from anywhere; outputs go to build/hil_plant_tb/.
# Prints @@CHECK lines (verif/runner protocol); exits non-zero on any FAIL or tool error.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
OUT="$ROOT/build/hil_plant_tb"
rm -rf "$OUT"
mkdir -p "$OUT"
cd "$OUT"

python3 "$ROOT/hil/plant_rtl/tb/plant_tb.py" gen "$OUT"
xvhdl --2008 --nolog "$ROOT/hil/plant_rtl/buckboost_plant.vhd" >xvhdl.out || { cat xvhdl.out; exit 1; }
xvlog --sv --nolog "$ROOT/hil/plant_rtl/tb/tb_buckboost_plant.sv" >xvlog.out || { cat xvlog.out; exit 1; }
xelab --nolog -debug off tb_buckboost_plant -s tb_plant >xelab.out || { cat xelab.out; exit 1; }
xsim --nolog tb_plant -R --testplusarg stim=stim.txt --testplusarg dump=dump.txt >xsim.out || { cat xsim.out; exit 1; }
grep -E "^tb:|ERROR|FATAL" xsim.out || true
python3 "$ROOT/hil/plant_rtl/tb/plant_tb.py" check "$OUT"
