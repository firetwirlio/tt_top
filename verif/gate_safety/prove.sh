#!/usr/bin/env bash
# Check combinational commands at the synthesized submission pins.
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sources=()
while IFS= read -r source; do
    case "$source" in ''|'#'*) continue ;; esac
    sources+=("$source")
done <layout/digital/tt_um_cdbn_psu/sources.txt
scripts/vhdl2v.sh tt_um_cdbn_psu "$work/candidate.v" "${sources[@]}"
cp verif/gate_safety/{properties.v,prove.ys} "$work/"
(cd "$work" && yosys -Q -T -s prove.ys)
echo '@@CHECK pins.gate_interlock_and_shutdown PASS'
