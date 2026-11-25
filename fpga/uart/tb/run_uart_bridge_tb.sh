#!/usr/bin/env bash
# uart_bridge testbench in xsim. Outputs go to build/uart_bridge_tb/.
# Prints @@CHECK lines (verif/runner protocol); exits non-zero on any FAIL or tool error.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
OUT="$ROOT/build/uart_bridge_tb"
rm -rf "$OUT"
mkdir -p "$OUT"
cd "$OUT"

for f in uart_rx uart_tx uart_bridge; do
    xvhdl --2008 --nolog "$ROOT/fpga/uart/$f.vhd" >>xvhdl.out || { cat xvhdl.out; exit 1; }
done
xvlog --sv --nolog "$ROOT/fpga/uart/tb/tb_uart_bridge.sv" >xvlog.out || { cat xvlog.out; exit 1; }
xelab --nolog -debug off tb_uart_bridge -s tb_bridge >xelab.out || { cat xelab.out; exit 1; }
xsim --nolog tb_bridge -R >xsim.out || { cat xsim.out; exit 1; }
grep -E "ERROR|FATAL" xsim.out || true
grep "^@@CHECK" xsim.out
! grep -q "^@@CHECK.* FAIL" xsim.out
