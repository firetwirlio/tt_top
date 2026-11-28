"""Run the source inventory and lint error path with the operating system's Bash."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


class LintInventoryTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        (self.root / "scripts").mkdir()
        self.script = self.root / "scripts" / "lint.sh"
        shutil.copy(Path(__file__).resolve().parents[1] / "lint.sh", self.script)

    def lint(self):
        return subprocess.run(["/bin/bash", self.script], cwd=self.root,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                              env=dict(os.environ, LINT_SCOPE="container"))

    def test_git_inventory_failure_stops_lint(self):
        result = self.lint()
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertIn("cannot enumerate source files", result.stdout)

    def test_dirty_source_with_spaces_is_actually_checked(self):
        subprocess.run(["git", "init", "-q", self.root], check=True)
        source = self.root / "untested file.py"
        source.write_text("x = 2\n")
        passed = self.lint()
        self.assertEqual(passed.returncode, 0, passed.stdout)
        self.assertIn("PASS  Python compile (1 files)", passed.stdout)
        source.write_text("invalid = >\n")
        failed = self.lint()
        self.assertNotEqual(failed.returncode, 0, failed.stdout)
        self.assertIn("FAIL  Python compile (1 files)", failed.stdout)


if __name__ == "__main__":
    unittest.main()
