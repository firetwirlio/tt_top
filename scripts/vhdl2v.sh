#!/usr/bin/env bash
# Convert a VHDL-2008 design to a Verilog netlist for LibreLane (plan-revA HDL: ghdl --synth).
#   scripts/vhdl2v.sh <top_entity> <out.v> <file.vhd>...
# Runs inside the container (make harden calls it through $(CTR)).
set -euo pipefail
[ $# -ge 3 ] || { echo "usage: $0 <top_entity> <out.v> <file.vhd>..." >&2; exit 2; }
top="$1"; out="$2"; shift 2
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
ghdl -a --std=08 --workdir="$work" "$@"
mkdir -p "$(dirname "$out")"
ghdl --synth --std=08 --workdir="$work" --out=verilog "$top" > "$out"
echo "vhdl2v: $top -> $out ($(grep -c '' "$out") lines)"
