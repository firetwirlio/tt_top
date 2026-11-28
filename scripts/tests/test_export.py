"""Exercise the public export boundary with throwaway, non-manufacturable fixtures."""
from pathlib import Path
import hashlib
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

import yaml


ROOT = Path(__file__).resolve().parents[2]
TOP = "tt_um_cdbn_psu"


class ExportTest(unittest.TestCase):
    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory()
        self.addCleanup(self.scratch.cleanup)
        self.root = Path(self.scratch.name)
        for name in ("scripts/export.sh", "scripts/export_submission.py",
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
        for view in ("gds", "lef"):
            directory = self.final / view
            directory.mkdir(parents=True)
            (directory / f"{TOP}.{view}").write_text("Synthetic test fixture only\n")
        self.stage = self.root / "build/export"

    def run_export(self, publish=False, expected=0):
        env = dict(os.environ, EXPORT_TO_TT="1" if publish else "0", RUN_TAG="latest")
        env["PYTHON"] = sys.executable
        run = subprocess.run(["bash", "scripts/export.sh", TOP], cwd=self.root,
                             env=env, text=True, capture_output=True)
        self.assertEqual(run.returncode, expected, run.stdout + run.stderr)
        return run

    def test_mismatch_rejects_publish_before_copy(self):
        before = (self.public / "info.yaml").read_bytes()
        result = self.run_export(True, 1)
        self.assertIn("project.top_module", result.stderr)
        self.assertEqual((self.public / "info.yaml").read_bytes(), before)
        self.assertFalse((self.public / "gds").exists())
        self.assertEqual(yaml.safe_load((self.stage / "info.yaml").read_text())["project"]["top_module"], TOP)

    def test_approved_public_copy_matches_manifest_on_repeat(self):
        self.run_export()
        self.assertFalse((self.public / "src").exists())
        # A human can keep formatting and unrelated fields in the approved public metadata.
        info = (self.stage / "info.yaml").read_text()
        self.assertEqual(yaml.safe_load(info)["project"]["author"], "Owner")
        (self.public / "info.yaml").write_text("# owner comment\n" + info)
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
