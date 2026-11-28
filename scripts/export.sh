#!/usr/bin/env bash
# Stage the top-level views. EXPORT_TO_TT=1 also installs the staged views into tt/.
set -euo pipefail
cd "$(dirname "$0")/.."
exec "${PYTHON:-python3}" scripts/export_submission.py "${1:-tt_um_cdbn_psu}"
