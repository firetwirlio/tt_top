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
scripts/vhdl2v.sh "$design" "build/harden/$design/$design.v" "${srcs[@]}"

tag="${RUN_TAG:-latest}"
librelane --pdk "${PDK:-sky130A}" --pdk-root "$PDK_ROOT" --manual-pdk \
          --run-tag "$tag" --overwrite "$cfg"

run="layout/digital/$design/runs/$tag"
metrics="$run/final/metrics.json"
python3 - "$metrics" <<'PY'
import json, sys
m = json.load(open(sys.argv[1]))
def get(k, default=None):
    return m.get(k, default)
# Every metric must be present; a missing key fails rather than defaulting to a pass.
zero_keys = [
    ("harden.drc_magic", "magic__drc_error__count"),
    ("harden.drc_klayout", "klayout__drc_error__count"),
    ("harden.drc_route", "route__drc_errors"),
    ("harden.lvs", "design__lvs_error__count"),
    ("harden.antenna", "antenna__violating__nets"),
    ("harden.setup", "timing__setup_vio__count"),
    ("harden.hold", "timing__hold_vio__count"),
    ("harden.max_slew", "design__max_slew_violation__count"),
    ("harden.max_cap", "design__max_cap_violation__count"),
]
checks = [(name, get(key) == 0) for name, key in zero_keys]
# TT analog rule: power pins are met4 stripes from <= 10 um above the bottom edge to >= 10 um
# below the top edge, at least 1.2 um wide (https://www.tinytapeout.com/specs/analog/).
import glob, re
lefs = glob.glob(sys.argv[1].replace("metrics.json", "lef/*.lef"))
if lefs:
    lef = open(lefs[0]).read()
    height = float(re.search(r"SIZE\s+[\d.]+\s+BY\s+([\d.]+)", lef).group(1))
    for net in ("VDPWR", "VGND"):
        block = re.search(rf"PIN {net}\b(.*?)END {net}", lef, re.S)
        rects = [tuple(map(float, r)) for r in re.findall(r"RECT\s+([\d.]+)\s+([\d.]+)\s+([\d.]+)\s+([\d.]+)", block.group(1))] if block else []
        ok = bool(rects) and all(y0 <= 10.0 and y1 >= height - 10.0 and x1 - x0 >= 1.2 for x0, y0, x1, y1 in rects)
        checks.append((f"harden.stripes_{net.lower()}", ok))
for name, ok in checks:
    print(f"@@CHECK {name} {'PASS' if ok else 'FAIL'}")
for name, key in (("harden.stdcell_area", "design__instance__area__stdcell"),
                  ("harden.instance_count", "design__instance__count"),
                  ("harden.setup_ws", "timing__setup__ws")):
    v = get(key)
    print(f"@@CHECK {name} {'PASS' if v is not None else 'FAIL'} value={v}")
PY
