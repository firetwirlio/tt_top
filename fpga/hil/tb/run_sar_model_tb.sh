#!/usr/bin/env bash
# sar_model (HIL SAR model) in xsim against D-20261118-sar-handshake. Outputs go to
# build/sar_model_tb/. Prints @@CHECK lines (verif/runner protocol); exits non-zero on any
# FAIL or tool error.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
OUT="$ROOT/build/sar_model_tb"
rm -rf "$OUT"
mkdir -p "$OUT"
cd "$OUT"

xvhdl --2008 --nolog "$ROOT/fpga/hil/sar_model.vhd" >xvhdl.out || { cat xvhdl.out; exit 1; }
xvlog --sv --nolog "$ROOT/fpga/hil/tb/tb_sar_model.sv" >xvlog.out || { cat xvlog.out; exit 1; }
xelab --nolog -debug off tb_sar_model -s tb_sar >xelab.out || { cat xelab.out; exit 1; }
xsim --nolog tb_sar -R >xsim.out || { cat xsim.out; exit 1; }
grep -E "^tb:|^@@CHECK|ERROR|FATAL" xsim.out || true
grep -q "^tb: done" xsim.out || { echo "tb did not finish" >&2; exit 1; }
! grep -q "^@@CHECK .* FAIL" xsim.out
