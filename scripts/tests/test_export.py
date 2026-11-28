"""Exercise the public export boundary with throwaway, non-manufacturable fixtures."""
from pathlib import Path
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

import yaml


ROOT = Path(__file__).resolve().parents[2]
TOP = "tt_um_cdbn_psu"
sys.path.insert(0, str(ROOT / "verif"))
sys.path.insert(0, str(ROOT / "scripts"))
from test_harden import write_fixture_files  # noqa: E402
from export_submission import checksum, install_verified  # noqa: E402


class ExportTest(unittest.TestCase):
    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory()
        self.addCleanup(self.scratch.cleanup)
        self.root = Path(self.scratch.name)
        for name in ("scripts/export.sh", "scripts/export_submission.py",
                     "scripts/precheck.sh", "scripts/precheck_receipt.py",
                     "layout/tt_info_overrides.yaml", "layout/tt_template/project.v.in"):
            target = self.root / name
            target.parent.mkdir(exist_ok=True, parents=True)
            shutil.copy(ROOT / name, target)
        self.public = self.root / "tt"
        (self.public / "docs").mkdir(parents=True)
        (self.public / "docs/info.md").write_text("Owner's datasheet\n")
        (self.public / "docs/diagram.png").write_bytes(b"Fixture illustration")
        (self.public / "info.yaml").write_text("project: {top_module: tt_um_example, author: Owner}\n")
        self.final = self.root / "layout/digital" / TOP / "runs/latest/final"
        write_fixture_files(self.final)
        self.stage = self.root / "build/export"

    def run_export(self, publish=False, expected=0):
        env = dict(os.environ, EXPORT_TO_TT="1" if publish else "0", RUN_TAG="latest")
        env["PYTHON"] = sys.executable
        run = subprocess.run(["bash", "scripts/export.sh", TOP], cwd=self.root,
                             env=env, text=True, capture_output=True)
        self.assertEqual(run.returncode, expected, run.stdout + run.stderr)
        return run

    def passing_receipts(self):
        # Use the production input walker on the real candidate tree. Copy its selected
        # files into the fixture unchanged, and add a clearly synthetic generated netlist.
        cfg = Path("layout/digital") / TOP / "config.yaml"
        sources = [line.strip() for line in (ROOT / cfg.with_name("sources.txt")).read_text().splitlines()
                   if line.strip() and not line.lstrip().startswith("#")]
        netlist = Path("build/harden") / TOP / f"{TOP}.v"
        receipt = subprocess.check_output([sys.executable, "scripts/harden_inputs.py", cfg, netlist,
                                           *sources], text=True, cwd=ROOT)
        for line in receipt.splitlines():
            name = line.split("  ", 1)[1]
            destination = self.root / name
            destination.parent.mkdir(exist_ok=True, parents=True)
            shutil.copy(ROOT / name, destination)
        generated = self.root / netlist
        generated.parent.mkdir(parents=True)
        generated.write_text("synthetic netlist\n")
        receipt += f"{hashlib.sha256(generated.read_bytes()).hexdigest()}  {netlist.as_posix()}\n"
        (self.final / "harden-inputs.sha256").write_text(receipt)
        self.output_receipt()

    def configure_fixture_precheck(self):
        # Exercise the actual private entry point, receipt writer, and publisher with a
        # throwaway tool pin. This stand-in only checks the paths and propagates failure.
        tools = self.root / "build/tt-support-tools"
        checker = tools / "precheck/precheck.py"
        checker.parent.mkdir(parents=True)
        checker.write_text(
            "from pathlib import Path\nimport os, sys\n"
            "gds = Path(sys.argv[2])\n"
            "assert sys.argv[1::2] == ['--gds', '--tech']\n"
            "assert gds.is_file() and gds.with_suffix('.v').is_file()\n"
            "assert (gds.parent.parent / 'lef' / (gds.stem + '.lef')).is_file()\n"
            "assert (gds.parent.parent / 'info.yaml').is_file()\n"
            "sys.exit(int(os.environ.get('PRECHECK_FIXTURE_EXIT', 0)))\n")
        for args in (["init", "-q"], ["add", "precheck/precheck.py"],
                     ["-c", "user.name=Fixture", "-c", "user.email=test@example.invalid",
                      "-c", "commit.gpgsign=false", "commit", "-qm", "Fixture checker"]):
            subprocess.run(["git", *args], cwd=tools, check=True)
        pin = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=tools, text=True).strip()
        interpreter = self.root / "build/precheck-venv/bin/python"
        interpreter.parent.mkdir(parents=True)
        interpreter.symlink_to(sys.executable)
        versions = self.root / "env/versions.txt"
        versions.write_text(f"PDK=sky130A\nTT_SUPPORT_TOOLS_SHA={pin}\n")
        receipt = self.final / "harden-inputs.sha256"
        lines = receipt.read_text().splitlines(keepends=True)
        receipt.write_text("".join(f"{checksum(versions)}  env/versions.txt\n"
                                   if line.endswith("  env/versions.txt\n") else line for line in lines))

    def run_precheck(self, failure=False, tool_exit=0):
        env = dict(os.environ, PRECHECK_FIXTURE_EXIT=str(tool_exit))
        result = subprocess.run(["bash", "scripts/precheck.sh", TOP], cwd=self.root,
                                env=env, text=True, capture_output=True)
        self.assertEqual(result.returncode == 0, not failure, result.stdout + result.stderr)

    def output_receipt(self):
        names = (f"gds/{TOP}.gds", f"lef/{TOP}.lef", "metrics.json")
        out = "".join(f"{hashlib.sha256((self.final / name).read_bytes()).hexdigest()}  {name}\n"
                      for name in names)
        (self.final / "harden-outputs.sha256").write_text(out)

    def test_mismatch_rejects_publish_before_copy(self):
        before = (self.public / "info.yaml").read_bytes()
        result = self.run_export(True, 1)
        self.assertIn("project.top_module", result.stderr)
        self.assertEqual((self.public / "info.yaml").read_bytes(), before)
        self.assertFalse((self.public / "gds").exists())
        self.assertEqual(yaml.safe_load((self.stage / "info.yaml").read_text())["project"]["top_module"], TOP)

    def test_approved_public_copy_matches_manifest_on_repeat(self):
        self.passing_receipts()
        self.run_export()
        self.assertFalse((self.public / "src").exists())
        # A human can keep formatting and unrelated fields in the approved public metadata.
        info = (self.stage / "info.yaml").read_text()
        self.assertEqual(yaml.safe_load(info)["project"]["author"], "Owner")
        (self.public / "info.yaml").write_text("# owner comment\n" + info)
        self.configure_fixture_precheck()
        self.run_export()
        self.run_precheck()
        for _ in range(2):
            self.run_export(True)
            manifest = (self.stage / "SHA256SUMS").read_text()
            filenames = set()
            for line in manifest.splitlines():
                checksum, name = line.split("  ", 1)
                filenames.add(name)
                self.assertEqual(hashlib.sha256((self.public / name).read_bytes()).hexdigest(), checksum)
                self.assertEqual((self.public / name).read_bytes(), (self.stage / name).read_bytes())
            self.assertEqual(filenames, {"src/project.v", f"gds/{TOP}.gds", f"gds/{TOP}.v",
                                         f"lef/{TOP}.lef", "docs/info.md", "docs/diagram.png", "info.yaml"})
            self.assertIn(f"module {TOP} (", (self.public / "src/project.v").read_text())
            self.assertTrue((self.public / "info.yaml").read_text().startswith("# owner comment"))

    def test_full_precheck_only_stages_even_with_publish_requested(self):
        self.passing_receipts()
        self.run_export()
        shutil.copy(self.stage / "info.yaml", self.public / "info.yaml")
        points = yaml.safe_load((ROOT / "verif/simpoints.yaml").read_text())["simpoints"]
        command = next(p["command"] for p in points if p["id"] == "layout.precheck.top")
        # Exercise the real make/export recipe. Stand in only for the external precheck.
        fake_docker = self.root / "docker"
        fake_docker.write_text("#!/bin/sh\necho 'fixture precheck failed' >&2\nexit 73\n")
        fake_docker.chmod(0o755)
        for flags in ("", "-- EXPORT_TO_TT=1"):
            with self.subTest(makeflags=flags):
                env = dict(os.environ, EXPORT_TO_TT="1", MAKEFLAGS=flags, USE_CONTAINER="1",
                           PYTHON=sys.executable, PATH=f"{self.root}:{os.environ['PATH']}")
                run = subprocess.run(command, shell=True, cwd=self.root, env=env,
                                     text=True, capture_output=True)
                self.assertNotEqual(run.returncode, 0)
                self.assertIn("fixture precheck failed", run.stderr)
                self.assertTrue((self.stage / f"gds/{TOP}.gds").is_file())
                self.assertFalse((self.public / "gds").exists())

    def test_refuse_unverified_harden_even_with_approved_metadata(self):
        self.passing_receipts()
        self.run_export()
        shutil.copy(self.stage / "info.yaml", self.public / "info.yaml")
        for name in ("harden-inputs.sha256", "harden-outputs.sha256"):
            path = self.final / name
            original = path.read_bytes()
            path.unlink()
            self.assertIn("Missing successful harden receipt", self.run_export(True, 1).stderr)
            path.write_bytes(original)
        for path in (self.final / "harden-inputs.sha256", self.final / "harden-outputs.sha256",
                     self.final / "gds" / f"{TOP}.gds", self.final / "lef" / f"{TOP}.lef",
                     self.final / "metrics.json", self.root / "rtl/regmap/gen/regmap_pkg.vhd",
                     self.root / "build/harden" / TOP / f"{TOP}.v"):
            original = path.read_bytes()
            path.write_bytes(original + b"changed\n")
            self.assertIn("receipt differs", self.run_export(True, 1).stderr)
            path.write_bytes(original)
        metrics_file = self.final / "metrics.json"
        metrics = json.loads(metrics_file.read_text())
        metrics["design__max_slew_violation__count"] = 134
        metrics_file.write_text(json.dumps(metrics))
        self.output_receipt()  # even a matching receipt cannot override failed checks
        self.assertIn("fail the harden checks", self.run_export(True, 1).stderr)
        self.assertFalse((self.public / "gds").exists())

    def test_publish_requires_matching_precheck(self):
        self.passing_receipts()
        self.run_export()
        shutil.copy(self.stage / "info.yaml", self.public / "info.yaml")
        self.assertIn("precheck", self.run_export(True, 1).stderr)
        self.assertFalse((self.public / "gds").exists())
        self.configure_fixture_precheck()
        self.run_export()
        self.run_precheck()
        for key in ("gds", "lef", "template", "metadata"):
            with self.subTest(changed=key):
                paths = {"gds": self.final / "gds" / f"{TOP}.gds",
                         "lef": self.final / "lef" / f"{TOP}.lef",
                         "template": self.root / "layout/tt_template/project.v.in",
                         "metadata": self.public / "info.yaml"}
                path = paths[key]
                original = path.read_bytes()
                path.write_bytes(original + b"\n")
                self.output_receipt()
                self.assertIn("stale Tiny Tapeout precheck", self.run_export(True, 1).stderr)
                self.assertFalse((self.public / "gds").exists())
                path.write_bytes(original)
                self.output_receipt()
        # A colocated alternate LEF is preferred by the upstream tool. Its pass does
        # not qualify the different LEF the installation would send to the shuttle.
        self.run_export()
        (self.stage / "gds" / f"{TOP}.lef").write_bytes(b"different abstract")
        self.run_precheck()
        self.assertIn("stale Tiny Tapeout precheck", self.run_export(True, 1).stderr)
        self.run_precheck()
        self.run_precheck(failure=True, tool_exit=3)
        self.assertIn("precheck", self.run_export(True, 1).stderr)
        self.run_precheck()
        checker = self.root / "build/tt-support-tools/precheck/precheck.py"
        checker.write_text("# modified cached checker\n")
        self.run_precheck(failure=True)
        self.assertIn("precheck", self.run_export(True, 1).stderr)
        self.assertFalse((self.public / "gds").exists())

    def test_invalid_last_destination_preserves_previous_public_views(self):
        self.passing_receipts()
        self.run_export()
        shutil.copy(self.stage / "info.yaml", self.public / "info.yaml")
        (self.public / "gds").mkdir()
        old_gds = self.public / f"gds/{TOP}.gds"
        old_gds.write_bytes(b"previous submission")
        self.configure_fixture_precheck()
        self.run_precheck()
        (self.public / "src/project.v").mkdir(parents=True)
        self.assertIn("Invalid destination", self.run_export(True, 1).stderr)
        self.assertEqual(old_gds.read_bytes(), b"previous submission")
        self.assertFalse((self.public / f"lef/{TOP}.lef").exists())

    def test_failed_late_install_restores_replaced_views(self):
        staged = self.root / "staged"
        views = [Path(f"gds/{TOP}.gds"), Path(f"lef/{TOP}.lef"), Path("src/project.v")]
        for path in views:
            (staged / path).parent.mkdir(parents=True)
            (staged / path).write_bytes(b"new content")
        old_gds = self.public / views[0]
        old_gds.parent.mkdir()
        old_gds.write_bytes(b"previous content")
        hashes = {path: checksum(staged / path) for path in views}
        replace = Path.replace

        def fail_last(source, target):
            if target == self.public / "src/project.v":
                raise OSError("injected installation failure")
            return replace(source, target)

        with patch.object(Path, "replace", fail_last), self.assertRaisesRegex(OSError, "injected"):
            install_verified(staged, self.public, hashes)
        self.assertEqual(old_gds.read_bytes(), b"previous content")
        self.assertFalse((self.public / views[1]).exists())
        self.assertFalse((self.public / views[2]).exists())

    def test_missing_or_empty_views_preserve_public_copy(self):
        self.run_export()
        shutil.copy(self.stage / "info.yaml", self.public / "info.yaml")
        for kind in ("gds", "lef"):
            view = self.final / kind / f"{TOP}.{kind}"
            original = view.read_bytes()
            view.unlink()
            self.run_export(True, 1)
            view.touch()
            self.run_export(True, 1)
            view.write_bytes(original)
        self.assertFalse((self.public / "gds").exists())


if __name__ == "__main__":
    unittest.main()
