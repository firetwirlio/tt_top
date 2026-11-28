#!/usr/bin/env python3
"""Exercise the production harden command and full runner with synthetic LibreLane output."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

import yaml

ROOT = Path(__file__).resolve().parents[1]
DESIGN = "tt_um_cdbn_psu"
sys.path.insert(0, str(ROOT / "scripts"))
from check_harden import VALUES, ZERO_METRICS  # noqa: E402


def invoke(command, **kwargs):
    return subprocess.run(command, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, **kwargs)


def write_fixture_files(final):
    (final / "gds").mkdir(parents=True, exist_ok=True)
    (final / "lef").mkdir(parents=True, exist_ok=True)
    (final / "gds" / f"{DESIGN}.gds").write_bytes(b"fixture")
    values = dict.fromkeys(ZERO_METRICS.values(), 0)
    values.update(dict.fromkeys(VALUES.values(), 1))
    (final / "metrics.json").write_text(json.dumps(values))
    pins = []
    for net, start, end in [("VDPWR", "154.46", "157.46"), ("VGND", "160.46", "163.46")]:
        pins.append(f"PIN {net}\n  PORT\n    LAYER met4 ;\n    RECT {start} 0 {end} 225.76 ;\n  END\nEND {net}")
    lef = final / "lef" / f"{DESIGN}.lef"
    lef.write_text(f"MACRO {DESIGN}\nSIZE 334.88 BY 225.76 ;\n" + "\n".join(pins) + f"\nEND {DESIGN}\n")
    return lef


def copy_runner_fixture(work):
    # Keep the production Makefile, command, sim point and limits. Only replace the two EDA tools.
    (work / "verif/runner").mkdir(parents=True)
    shutil.copy(ROOT / "Makefile", work)
    shutil.copy(ROOT / "verif/runner/run.py", work / "verif/runner")
    entries = yaml.safe_load((ROOT / "verif/simpoints.yaml").read_text())["simpoints"]
    point = next(sp for sp in entries if sp["id"] == "layout.harden.top")
    (work / "verif/simpoints.yaml").write_text(yaml.safe_dump({"version": 1, "simpoints": [point]}))
    for dirname in ["scripts", "env", "rtl", "layout"]:
        shutil.copytree(ROOT / dirname, work / dirname, ignore=shutil.ignore_patterns("runs", "__pycache__"))
    tools = work / "tools"
    tools.mkdir()
    for name, body in {
        "python3": f'exec "{sys.executable}" "$@"',
        "ghdl": 'if [ "$1" = "--synth" ]; then echo fixture; fi',
        "librelane": 'final="layout/digital/tt_um_cdbn_psu/runs/latest/final"\nrm -rf "$final"\n'
                     'mkdir -p "$(dirname "$final")"\ncp -R fixture "$final"',
    }.items():
        path = tools / name
        path.write_text("#!/bin/sh\nset -eu\n" + body + "\n")
        path.chmod(0o755)
    env = dict(os.environ, PATH=f"{tools}:{os.environ['PATH']}", PDK_ROOT="/fixture", RUN_TAG="latest")
    for variable in ("MAKEFLAGS", "GNUMAKEFLAGS", "MFLAGS"):
        env.pop(variable, None)
    return env


def main():
    with tempfile.TemporaryDirectory() as temporary:
        work = Path(temporary)
        env = copy_runner_fixture(work)
        final = work / "fixture"
        for case in ("valid", "extra_valid", "wrong_layer", "missing_lef", "slew", "wrong_top", "mixed_layers",
                     "swapped_anchors", "overlap", "touching", "partial_anchor",
                     "previous_placement", "short_stripe", "thin_stripe", "missing_gds", "missing_metric", "bad_numeric"):
            lef = write_fixture_files(final)
            if case == "extra_valid":
                text = lef.read_text().replace("157.46 225.76 ;", "157.46 225.76 ;\n    RECT 194 0 195.6 225.76 ;")
                lef.write_text(text.replace("163.46 225.76 ;", "163.46 225.76 ;\n    RECT 213.435 0 215.035 225.76 ;"))
            elif case == "wrong_layer":
                lef.write_text(lef.read_text().replace("LAYER met4", "LAYER met1"))
            elif case == "missing_lef":
                lef.unlink()
            elif case == "wrong_top":
                lef.write_text(lef.read_text().replace(DESIGN, "decoy"))
            elif case == "mixed_layers":
                lef.write_text(lef.read_text().replace("  END", "    LAYER met3 ; RECT 160.46 0 163.46 225 ;\n  END", 1))
            elif case == "swapped_anchors":
                text = lef.read_text().replace("154.46 0 157.46", "SAVED")
                lef.write_text(text.replace("160.46 0 163.46", "154.46 0 157.46").replace("SAVED", "160.46 0 163.46"))
            elif case in ("overlap", "touching"):
                # Both nominal SAR stripes remain correct. An extra digital-region
                # VDPWR stripe intersects (or just touches) another VGND stripe.
                start = "194.8" if case == "overlap" else "195.6"
                text = lef.read_text().replace("157.46 225.76 ;", "157.46 225.76 ;\n    RECT 194 0 195.6 225.76 ;")
                lef.write_text(text.replace("163.46 225.76 ;", f"163.46 225.76 ;\n    RECT {start} 0 197 225.76 ;"))
            elif case == "partial_anchor":
                # A legal 1.2 µm TT stripe cannot substitute for the full 3 µm SAR hookup.
                lef.write_text(lef.read_text().replace("154.46 0 157.46", "154.46 0 155.66"))
            elif case == "previous_placement":
                lef.write_text(lef.read_text().replace(".46 ", " "))
            elif case == "short_stripe":
                lef.write_text(lef.read_text().replace("163.46 225.76", "163.46 215"))
            elif case == "thin_stripe":
                lef.write_text(lef.read_text().replace("154.46 0 157.46", "154.46 0 155.659"))
            elif case == "missing_gds":
                (final / "gds" / f"{DESIGN}.gds").unlink()
            elif case in ("slew", "missing_metric", "bad_numeric"):
                metrics = final / "metrics.json"
                values = json.loads(metrics.read_text())
                if case == "slew":
                    values[ZERO_METRICS["max_slew"]] = 58
                elif case == "bad_numeric":
                    values[ZERO_METRICS["max_slew"]] = False
                else:
                    del values[ZERO_METRICS["drc_klayout"]]
                metrics.write_text(json.dumps(values))

            expected = case in ("valid", "extra_valid")
            direct = invoke([sys.executable, ROOT / "scripts/check_harden.py", final, DESIGN], cwd=work)
            if (direct.returncode == 0) != expected or (" FAIL" in direct.stdout) == expected:
                raise AssertionError(f"{case} direct:\n{direct.stdout}")
            if case in ("valid", "wrong_layer", "missing_lef", "slew", "swapped_anchors", "touching", "previous_placement"):
                result = invoke(["make", "-s", "USE_CONTAINER=0", "full"], cwd=work, env=env)
                if (result.returncode == 0) != expected:
                    raise AssertionError(f"{case} make full:\n{result.stdout}")
                if expected:
                    location = work / "layout/digital" / DESIGN / "runs/latest/final"
                    for base, filename in [(work, "harden-inputs.sha256"), (location, "harden-outputs.sha256")]:
                        checked = invoke(["sha256sum", "-c", location / filename], cwd=base)
                        if checked.returncode:
                            raise AssertionError(checked.stdout)
            print(f"@@CHECK harden_checker.{case} PASS")

        # The same checker must follow a future approved placement. The synthetic
        # fixture stays at the original site while we move its configuration first.
        config = work / "layout/digital" / DESIGN / "config.yaml"
        original_config = config.read_text()
        settings = yaml.safe_load(original_config)
        placement = settings["MACROS"]["sar_adc_wrap"]["instances"]["u_sar"]
        placement["location"][0] = 0.92
        config.write_text(yaml.safe_dump(settings))
        lef = write_fixture_files(final)
        check = [sys.executable, ROOT / "scripts/check_harden.py", final, DESIGN]
        if not invoke(check, cwd=work).returncode:
            raise AssertionError("stale top stripes passed after moving the SAR")
        lef.write_text(lef.read_text().replace(".46 ", ".92 "))
        result = invoke(check, cwd=work)
        if result.returncode:
            raise AssertionError(result.stdout)
        print("@@CHECK harden_checker.placement_transform PASS")
        placement["orientation"] = "S"
        config.write_text(yaml.safe_dump(settings))
        result = invoke(check, cwd=work)
        if not result.returncode or "orientation" not in result.stdout:
            raise AssertionError(result.stdout)
        print("@@CHECK harden_checker.unsupported_orientation PASS")
        config.write_text(original_config)

        # Tampering with the selected LEF must stop before LibreLane runs.
        macro = work / "layout/lef/sar_adc_wrap.lef"
        with macro.open("a") as fout:
            fout.write("\n# fixture modification\n")
        result = invoke(["make", "-s", "USE_CONTAINER=0", "harden"], cwd=work, env=env)
        if not result.returncode or "unreviewed SAR view" not in result.stdout:
            raise AssertionError(result.stdout)
        print("@@CHECK harden_checker.changed_input PASS")


if __name__ == "__main__":
    main()
