#!/usr/bin/env bash
# hil_core in xsim: the harness scenarios (hil/host/harness.py) through the register bus,
# traces scored against the psumodel plant. Outputs go to build/hil_core_tb/ (dump.txt is
# also what run_harness.py board --sim compares the board against).
# Prints @@CHECK lines (verif/runner protocol); exits non-zero on any FAIL or tool error.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
OUT="$ROOT/build/hil_core_tb"
rm -rf "$OUT"
mkdir -p "$OUT"
cd "$OUT"

python3 "$ROOT/hil/host/run_harness.py" sim-gen "$OUT"
for f in hil/plant_rtl/buckboost_plant.vhd fpga/hil/gate_gen.vhd fpga/hil/hil_core.vhd; do
    xvhdl --2008 --nolog "$ROOT/$f" >>xvhdl.out || { cat xvhdl.out; exit 1; }
done
xvlog --sv --nolog "$ROOT/fpga/hil/tb/tb_hil_core.sv" >xvlog.out || { cat xvlog.out; exit 1; }
xelab --nolog -debug off tb_hil_core -s tb_core >xelab.out || { cat xelab.out; exit 1; }
xsim --nolog tb_core -R --testplusarg stim=stim.txt --testplusarg dump=dump.txt >xsim.out \
    || { cat xsim.out; exit 1; }
grep -E "^tb:|ERROR|FATAL" xsim.out || true
python3 "$ROOT/hil/host/run_harness.py" sim-check "$OUT"
