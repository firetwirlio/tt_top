#!/usr/bin/env bash
# Harden one macro with LibreLane: VHDL -> Verilog netlist -> LibreLane run.
#   scripts/harden.sh <design>     (layout/digital/<design>/config.yaml, rtl/src/<design>/*.vhd)
# Runs inside the container. Prints @@CHECK lines for the runner.
set -euo pipefail
cd "$(dirname "$0")/.."
design="${1:?usage: $0 <design>}"
cfg="layout/digital/$design/config.yaml"
[ -f "$cfg" ] || { echo "harden: no $cfg" >&2; exit 2; }
# Sources: layout/digital/<design>/sources.txt if present, else rtl/src/<design>/*.vhd.
list="layout/digital/$design/sources.txt"
if [ -f "$list" ]; then
    mapfile -t srcs < <(grep -v -E '^\s*(#|$)' "$list")
else
    mapfile -t srcs < <(find "rtl/src/$design" -name '*.vhd' | sort)
fi
# Hash actual synthesis and flow inputs before synthesis. Verify again at completion to
# detect a concurrent edit. Keep a failed run's provenance available to the owner.
snapshot="$(mktemp)"
trap 'rm -f "$snapshot"' EXIT
netlist="build/harden/$design/$design.v"
python3 scripts/harden_inputs.py "$cfg" "$netlist" "${srcs[@]}" > "$snapshot"
scripts/vhdl2v.sh "$design" "$netlist" "${srcs[@]}"
sha256sum "$netlist" >> "$snapshot"

tag="${RUN_TAG:-latest}"
librelane --pdk "${PDK:-sky130A}" --pdk-root "$PDK_ROOT" --manual-pdk \
          --run-tag "$tag" --overwrite "$cfg"

final="layout/digital/$design/runs/$tag/final"
rm -f "$final/harden-outputs.sha256"
cp "$snapshot" "$final/harden-inputs.sha256"
sha256sum -c --status "$snapshot"
python3 scripts/check_harden.py "$final" "$design"
(cd "$final" && sha256sum "gds/$design.gds" "lef/$design.lef" metrics.json > harden-outputs.sha256)
