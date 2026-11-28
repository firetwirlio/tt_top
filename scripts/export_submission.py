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


def stage(top, final, destination):
    if not re.fullmatch(r"tt_um_[a-zA-Z0-9_]+", top):
        raise ValueError(f"Invalid TT top name: {top}")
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


def verify_harden(top, final, staged_hashes):
    from check_harden import check
    from harden_inputs import inputs

    for name in ("harden-inputs.sha256", "harden-outputs.sha256"):
        if not (final / name).is_file():
            raise ValueError(f"Missing successful harden receipt: {final / name}")
    config = Path("layout/digital") / top / "config.yaml"
    source_list = config.with_name("sources.txt")
    if source_list.exists():
        sources = [Path(line.strip()) for line in source_list.read_text().splitlines()
                   if line.strip() and not line.lstrip().startswith("#")]
    else:
        sources = sorted((Path("rtl/src") / top).rglob("*.vhd"))
    netlist = Path("build/harden") / top / f"{top}.v"
    expected_inputs = inputs(config, sources, netlist) + [netlist]
    output_paths = [Path("gds") / f"{top}.gds", Path("lef") / f"{top}.lef", Path("metrics.json")]
    # Recompute the complete recipe and the exact output set. A truncated or stale receipt
    # cannot pass by simply omitting a modified file. Paths are relative to their producer.
    current_inputs = "".join(f"{checksum(path)}  {path.as_posix()}\n" for path in expected_inputs)
    if current_inputs != (final / "harden-inputs.sha256").read_text():
        raise ValueError("Harden input receipt differs from current design inputs or netlist")
    current_outputs = {path: checksum(final / path) for path in output_paths}
    receipt = "".join(f"{digest}  {path.as_posix()}\n" for path, digest in current_outputs.items())
    if receipt != (final / "harden-outputs.sha256").read_text():
        raise ValueError("Harden output receipt differs from routed GDS, LEF or metrics")
    for path in output_paths[:2]:
        if staged_hashes[path] != current_outputs[path]:
            raise ValueError(f"Staged view differs from passing harden view: {path}")
    if not check(final, top):
        raise ValueError("Current routed views or metrics fail the harden checks")


def install_verified(staged, public, hashes):
    views = [path for path in hashes if path.parts[0] in ("gds", "lef", "src")]
    # Human-curated files and all target types must be valid before replacing the first view.
    for path, expected in hashes.items():
        target = public / path
        if path not in views:
            if checksum(target) != expected:
                raise ValueError(f"Public file changed while staging: {path}")
        elif (target.parent.is_symlink() or (target.parent.exists() and not target.parent.is_dir())
              or target.is_symlink() or (target.exists() and not target.is_file())):
            raise ValueError(f"Invalid destination for public view: {path}")

    with tempfile.TemporaryDirectory(prefix=".export-", dir=public) as work:
        next_dir, backup = Path(work) / "next", Path(work) / "previous"
        for path in views:
            target = public / path
            target.parent.mkdir(exist_ok=True)
            copy = next_dir / path
            copy.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(staged / path, copy)
            if checksum(copy) != hashes[path]:
                raise ValueError(f"Installation copy differs from staged view: {path}")
            if target.exists():
                previous = backup / path
                previous.parent.mkdir(parents=True, exist_ok=True)
                os.link(target, previous)
        installed = []
        try:
            for path in views:
                (next_dir / path).replace(public / path)
                installed.append(path)
            for path, expected in hashes.items():
                if checksum(public / path) != expected:
                    raise ValueError(f"Public export failed checksum verification: {path}")
        except (OSError, ValueError):
            for path in reversed(installed):
                if (backup / path).exists():
                    (backup / path).replace(public / path)
                else:
                    (public / path).unlink()
            raise


def export(top):
    build = Path("build")
    out = build / "export"
    public = Path("tt")
    final = Path("layout/digital") / top / "runs" / os.getenv("RUN_TAG", "latest") / "final"
    with tempfile.TemporaryDirectory(dir=build) as work:
        candidate = Path(work) / "stage"
        candidate.mkdir()
        differences = stage(top, final, candidate)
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
        verify_harden(top, final, hashes)
        install_verified(out, public, hashes)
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
