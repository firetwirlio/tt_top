#!/usr/bin/env bash
# Run Tiny Tapeout's precheck locally on the exported GDS (default: the build/export dry run).
#   scripts/precheck.sh [design] [export_dir]
# Fetches tt-support-tools at the commit pinned in env/versions.txt into build/, installs its
# Python requirements into build/precheck-venv and runs precheck.py on a snapshot.
# A successful run records the four checked file hashes for EXPORT_TO_TT=1.
set -euo pipefail
cd "$(dirname "$0")/.."
top="${1:-tt_um_cdbn_psu}"
dir="${2:-build/export}"
sha="$(sed -n 's/^TT_SUPPORT_TOOLS_SHA=//p' env/versions.txt)"
tools="build/tt-support-tools"
venv="build/precheck-venv"
# The container's PYTHONPATH points at its system packages (numpy 2.x), which would shadow
# the venv's pinned versions.
unset PYTHONPATH

if [ ! -d "$tools/.git" ] || [ "$(git -C "$tools" rev-parse HEAD 2>/dev/null)" != "$sha" ]; then
    rm -rf "$tools"
    git init -q "$tools"
    git -C "$tools" fetch -q --depth 1 https://github.com/TinyTapeout/tt-support-tools.git "$sha"
    git -C "$tools" checkout -q FETCH_HEAD
fi
if [ ! -x "$venv/bin/python" ]; then
    python3 -m venv "$venv"
    "$venv/bin/pip" install -q -r "$tools/precheck/requirements.txt"
fi
python3 scripts/precheck_receipt.py "$top" "$dir"
echo "@@CHECK precheck.$top PASS"
