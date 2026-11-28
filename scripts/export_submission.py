"""Stage a Tiny Tapeout submission and verify any installation in the public checkout."""
import fcntl
from hashlib import sha256
import os
from pathlib import Path
import re
import shutil
import sys
import tempfile

import yaml


def stage(top, destination):
    if not re.fullmatch(r"tt_um_[a-zA-Z0-9_]+", top):
        raise ValueError(f"Invalid TT top name: {top}")
    final = Path("layout/digital") / top / "runs" / os.getenv("RUN_TAG", "latest") / "final"
    for kind in ("gds", "lef"):
        name = Path(kind) / f"{top}.{kind}"
        source = final / name
        if not source.is_file() or source.stat().st_size == 0:
            raise ValueError(f"Missing or empty physical view: {source} (run make harden)")
        (destination / kind).mkdir()
        shutil.copyfile(source, destination / name)

    public_info = Path("tt/info.yaml")
    original = public_info.read_bytes()
    info = yaml.safe_load(original)
    overrides = yaml.safe_load(Path("layout/tt_info_overrides.yaml").read_bytes())
    differences = []
    for section, values in overrides.items():
        fields = info.setdefault(section, {})
        for key, value in values.items():
            if fields.get(key) != value:
                differences.append(f"{section}.{key}")
                fields[key] = value
    if info["project"]["top_module"] != top:
        raise ValueError(f"Staged metadata selects {info['project']['top_module']}, requested {top}")
    if not Path("tt/docs/info.md").is_file():
        raise ValueError("Missing public datasheet: tt/docs/info.md")
    # Preserve the bytes (including human formatting) when the metadata agrees.
    result = yaml.safe_dump(info, sort_keys=False).encode() if differences else original
    (destination / "info.yaml").write_bytes(result)
    shutil.copytree("tt/docs", destination / "docs")

    (destination / "src").mkdir()
    template = Path("layout/tt_template/project.v.in").read_text()
    stub = destination / "src/project.v"
    stub.write_text(template.replace("PROJECT_TOP", top))
    shutil.copyfile(stub, destination / "gds" / f"{top}.v")
    return differences


def checksum(path):
    digest = sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def export(top):
    build = Path("build")
    out = build / "export"
    public = Path("tt")
    with tempfile.TemporaryDirectory(dir=build) as work:
        candidate = Path(work) / "stage"
        candidate.mkdir()
        differences = stage(top, candidate)
        hashes = {path.relative_to(candidate): checksum(path)
                  for path in sorted(candidate.rglob("*")) if path.is_file()}
        manifest = "".join(f"{value}  {path.as_posix()}\n" for path, value in hashes.items())
        (candidate / "SHA256SUMS").write_text(manifest)
        if out.exists():
            out.rename(Path(work) / "previous")
        candidate.rename(out)

    if os.getenv("EXPORT_TO_TT") == "1":
        if differences:
            raise ValueError("Public metadata disagrees with staged fields: " + ", ".join(differences)
                             + ". Review build/export/info.yaml and update the public metadata first.")
        # info.yaml and docs/ are owner-curated. Compare them before changing any public files.
        for path, expected in hashes.items():
            if path.parts[0] in ("docs", "info.yaml") and checksum(public / path) != expected:
                raise ValueError(f"Public file changed while staging: {path}")
        for path in hashes:
            if path.parts[0] not in ("gds", "lef", "src"):
                continue
            target = public / path
            target.parent.mkdir(exist_ok=True)
            with tempfile.TemporaryDirectory(dir=target.parent) as work:
                copy = Path(work) / target.name
                shutil.copyfile(out / path, copy)
                copy.replace(target)
        for path, expected in hashes.items():
            if checksum(public / path) != expected:
                raise ValueError(f"Public export failed checksum verification: {path}")
        print(f"export: {top} verified in tt/ against {out}/SHA256SUMS")
    else:
        print(f"export: {top} staged in {out}/ (checksums: {out}/SHA256SUMS)")


if __name__ == "__main__":
    try:
        Path("build").mkdir(exist_ok=True)
        with Path("build/.export.lock").open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            export(sys.argv[1])
    except (OSError, ValueError, yaml.YAMLError) as exc:
        sys.exit(f"export: {exc}")
