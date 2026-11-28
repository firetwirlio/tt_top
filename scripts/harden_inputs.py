#!/usr/bin/env python3
"""List SHA-256s of inputs to the current hardening invocation, relative to the repo root."""
import argparse
from hashlib import sha256
from pathlib import Path
import sys

import yaml


def view_files(value, directory):
    if isinstance(value, dict):
        for child in value.values():
            yield from view_files(child, directory)
    elif isinstance(value, list):
        for entry in value:
            yield from view_files(entry, directory)
    elif isinstance(value, str) and value.startswith("dir::"):
        pattern = value.removeprefix("dir::")
        if not any(ch in pattern for ch in "*?["):
            yield directory / pattern
            return
        matches = sorted(directory.glob(pattern))
        if not matches:
            raise FileNotFoundError(f"{directory}/{pattern}")
        yield from matches


def inputs(config, sources, generated):
    settings = yaml.safe_load(config.read_text())
    paths = set(view_files(settings, config.parent))
    if generated.resolve() not in {p.resolve() for p in paths}:
        raise ValueError(f"{config} does not select synthesized netlist {generated}")
    paths = {p for p in paths if p.resolve() != generated.resolve()}
    paths.update(sources)
    paths.update([config, Path("env/versions.txt"), Path("Makefile"),
                  Path("scripts/harden.sh"), Path("scripts/harden_inputs.py"),
                  Path("scripts/check_harden.py"), Path("scripts/vhdl2v.sh")])
    source_list = config.with_name("sources.txt")
    if source_list.exists():
        paths.add(source_list)
    if settings.get("DESIGN_NAME") == "tt_um_cdbn_psu":
        pins = config.with_name("sar-views.sha256")
        paths.update((pins, Path("rtl/regmap/regmap.yaml")))
        physical = settings["MACROS"]["sar_adc_wrap"]
        selected = {p.resolve() for key in ("gds", "lef") for p in view_files(physical[key], config.parent)}
        pinned = set()
        for line in pins.read_text().splitlines():
            expected, filename = line.split()
            path = Path(filename)
            if sha256(path.read_bytes()).hexdigest() != expected:
                raise ValueError(f"unreviewed SAR view: {path} (see {pins})")
            pinned.add(path.resolve())
            paths.add(path)
        if selected != {p for p in pinned if p.suffix in (".gds", ".lef")}:
            raise ValueError(f"configured SAR GDS/LEF paths differ from {pins}")
    return sorted({path.resolve().relative_to(Path.cwd().resolve()) for path in paths})


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("config", type=Path)
    parser.add_argument("generated", type=Path)
    parser.add_argument("sources", type=Path, nargs="+")
    args = parser.parse_args()
    try:
        for input_path in inputs(args.config, args.sources, args.generated):
            print(f"{sha256(input_path.read_bytes()).hexdigest()}  {input_path.as_posix()}")
    except (OSError, KeyError, ValueError) as error:
        sys.exit(f"harden inputs: {error}")
