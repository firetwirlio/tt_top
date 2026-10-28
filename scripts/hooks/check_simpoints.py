#!/usr/bin/env python3
"""Pre-commit check for ROLE=verifier edits to verif/simpoints.yaml.

The verifier may add new sim point entries, but only with empty limits ({}), since limits
are human-owned and copied from the contract by a human. Existing entries must stay
exactly as they are, and none may be removed (that would weaken or drop a check).
"""
import subprocess
import sys

import yaml

PATH = "verif/simpoints.yaml"


def entries(rev):
    proc = subprocess.run(["git", "show", f"{rev}{PATH}"], capture_output=True, text=True)
    if proc.returncode != 0:
        return {}
    data = yaml.safe_load(proc.stdout) or {}
    return {sp.get("id"): sp for sp in data.get("simpoints") or [] if isinstance(sp, dict)}


def main():
    old = entries("HEAD:")
    try:
        new = entries(":")
    except yaml.YAMLError as e:
        print(f"pre-commit: {PATH} does not parse: {e}", file=sys.stderr)
        return 1
    errors = []
    for sid, sp in old.items():
        if sid not in new:
            errors.append(f"{sid}: removed (only a human may remove a sim point)")
        elif new[sid] != sp:
            errors.append(f"{sid}: existing entry changed (only a human may edit it)")
    for sid, sp in new.items():
        if sid not in old and sp.get("limits"):
            errors.append(f"{sid}: new entry has limits (leave limits: {{}}; a human sets them)")
    if errors:
        print(f"pre-commit: ROLE=verifier change to {PATH} rejected:", file=sys.stderr)
        for e in errors:
            print(f"  {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
