"""Bind a successful pinned Tiny Tapeout precheck to the bytes the exporter installs."""
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile


def checksum(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def views(top):
    return [Path("info.yaml"), Path(f"gds/{top}.gds"), Path(f"lef/{top}.lef"), Path(f"gds/{top}.v")]


def expected(top, hashes):
    pin = re.search(r"^TT_SUPPORT_TOOLS_SHA=([0-9a-f]{40})$", Path("env/versions.txt").read_text(), re.M)
    if pin is None:
        raise ValueError("Missing Tiny Tapeout commit pin in env/versions.txt")
    return {"tools_sha": pin.group(1), "pdk": os.getenv("PDK") or "sky130A",
            "files": {str(name): hashes[name] for name in views(top)}}


def receipt_path(top):
    return Path("build/precheck-passes") / f"{top}.json"


def require_pass(top, hashes):
    receipt = receipt_path(top)
    if not receipt.is_file() or json.loads(receipt.read_text()) != expected(top, hashes):
        raise ValueError("Missing or stale Tiny Tapeout precheck for this export. Run make precheck on build/export.")


def run(top, directory):
    if not re.fullmatch(r"tt_um_[a-zA-Z0-9_]+", top):
        raise ValueError(f"Invalid TT top name: {top}")
    record = receipt_path(top)
    record.parent.mkdir(parents=True, exist_ok=True)
    tools = Path("build/tt-support-tools/precheck")
    python = Path("build/precheck-venv/bin/python").absolute()
    with Path("build/.export.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        record.unlink(missing_ok=True)
        with tempfile.TemporaryDirectory(dir=record.parent) as temp:
            snapshot = Path(temp)
            # The upstream checker prefers adjacent metadata and LEF over the project-level
            # copies. Feed it an isolated snapshot so later staging cannot change its inputs.
            for name in views(top):
                source = directory / name
                adjacent = directory / "gds" / name.name
                if adjacent.is_file():
                    source = adjacent
                target = snapshot / name
                target.parent.mkdir(exist_ok=True)
                shutil.copyfile(source, target)
            receipt = expected(top, {name: checksum(snapshot / name) for name in views(top)})
            head = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=tools, text=True).strip()
            if head != receipt["tools_sha"]:
                raise ValueError(f"Precheck tool checkout differs from pinned revision: {head}")
            subprocess.run(["git", "diff", "--quiet", "HEAD", "--", ":/"], cwd=tools, check=True)
            gds = (snapshot / "gds" / f"{top}.gds").resolve()
            subprocess.run([python, "precheck.py", "--gds", gds, "--tech", receipt["pdk"]], cwd=tools, check=True)
            result = snapshot / "pass.json"
            result.write_text(json.dumps(receipt, indent=2) + "\n")
            result.replace(record)


if __name__ == "__main__":
    try:
        run(sys.argv[1], Path(sys.argv[2]))
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(f"precheck: {error}")
