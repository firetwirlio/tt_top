#!/usr/bin/env bash
# Run the public datasheet's gate-disabled test with pin-level ADC surrogates.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
ghdl=${GHDL:-ghdl}
while IFS= read -r source; do
    case "$source" in ''|'#'*) continue ;; esac
    "$ghdl" -a --std=08 "$root/$source"
done < "$root/layout/digital/tt_um_cdbn_psu/sources.txt"
"$ghdl" -a --std=08 "$root/verif/submission/tb_bringup.vhd"
"$ghdl" -e --std=08 tb_bringup
"$ghdl" -r --std=08 tb_bringup --assert-level=error --ieee-asserts=disable-at-0 | sed 's/^.*(report note): \(@@CHECK .*\)$/\1/'
