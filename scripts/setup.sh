#!/usr/bin/env bash
# One-time setup per clone: submodules, git hooks, environment check.
set -euo pipefail
cd "$(dirname "$0")/.."

git submodule update --init --recursive
git config core.hooksPath .githooks
echo "setup: git hooks wired to .githooks (ROLE=verifier|implementer restricts commits)"

scripts/check_env.sh "$@" || echo "setup: fix the FAIL lines above, then re-run scripts/check_env.sh"
