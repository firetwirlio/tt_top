#!/usr/bin/env python3
"""Self-test for verif/runner/run.py. Prints one @@CHECK line per test (it is a sim point itself)."""
import contextlib
import io
import json
import pathlib
import subprocess
import sys
import tempfile
import textwrap
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import run  # noqa: E402

GOOD = {
    "id": "rtl.demo.a", "block": "demo", "req_ids": ["REQ-demo-01"], "tool": "sh",
    "command": "echo '@@CHECK REQ-demo-01 PASS value=3'", "limits": {}, "runtime_est": "1s",
    "inputs": [], "set": "quick", "owner": "blake",
}


def manifest(tmp, points):
    path = pathlib.Path(tmp) / "simpoints.yaml"
    path.write_text(json.dumps({"version": 1, "simpoints": points}))  # JSON is valid YAML
    return path


def make_root(tmp, points, reqs):
    root = pathlib.Path(tmp)
    (root / "verif" / "state").mkdir(parents=True)
    (root / "docs" / "contracts").mkdir(parents=True)
    manifest(root / "verif", points)
    (root / "docs" / "contracts" / "demo.yaml").write_text(
        json.dumps({"requirements": [{"id": r} for r in reqs]}))
    (root / "docs" / "contracts" / "TEMPLATE.yaml").write_text(
        json.dumps({"requirements": [{"id": "REQ-template-01"}]}))
    subprocess.run(["git", "init", "-q"], cwd=root, check=True)
    return root


class ManifestTests(unittest.TestCase):
    def test_valid_manifest_loads(self):
        with tempfile.TemporaryDirectory() as tmp:
            self.assertEqual(len(run.load_manifest(manifest(tmp, [GOOD]))), 1)

    def test_missing_key_rejected(self):
        bad = {k: v for k, v in GOOD.items() if k != "owner"}
        with tempfile.TemporaryDirectory() as tmp, self.assertRaises(run.ManifestError):
            run.load_manifest(manifest(tmp, [bad]))

    def test_duplicate_id_rejected(self):
        with tempfile.TemporaryDirectory() as tmp, self.assertRaises(run.ManifestError):
            run.load_manifest(manifest(tmp, [GOOD, dict(GOOD)]))

    def test_bad_set_and_runtime_rejected(self):
        with tempfile.TemporaryDirectory() as tmp, self.assertRaises(run.ManifestError):
            run.load_manifest(manifest(tmp, [dict(GOOD, set="nightly", runtime_est="soon")]))

    def test_unknown_limit_key_rejected(self):
        with tempfile.TemporaryDirectory() as tmp, self.assertRaises(run.ManifestError):
            run.load_manifest(manifest(tmp, [dict(GOOD, limits={"tolerance": 1})]))


class CoverageTests(unittest.TestCase):
    def test_req_without_simpoint(self):
        errs = run.coverage_errors([GOOD], {"REQ-demo-01": "demo.yaml", "REQ-demo-02": "demo.yaml"})
        self.assertEqual(len(errs), 1)
        self.assertIn("REQ-demo-02", errs[0])

    def test_simpoint_req_not_in_contract(self):
        self.assertIn("no contract", run.coverage_errors([GOOD], {})[0])

    def test_draft_req_may_be_listed(self):
        self.assertEqual(run.coverage_errors([GOOD], {}, {"REQ-demo-01": "demo.yaml"}), [])

    def test_draft_req_without_simpoint_ok(self):
        drafts = {"REQ-demo-01": "demo.yaml", "REQ-demo-02": "demo.yaml"}
        self.assertEqual(run.coverage_errors([GOOD], {}, drafts), [])

    def test_req_in_contract_and_draft(self):
        errs = run.coverage_errors([GOOD], {"REQ-demo-01": "a.yaml"}, {"REQ-demo-01": "b.yaml"})
        self.assertIn("both", errs[0])

    def test_template_contract_ignored(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = make_root(tmp, [GOOD], ["REQ-demo-01"])
            self.assertEqual(set(run.contract_reqs(root / "docs" / "contracts")), {"REQ-demo-01"})


class EvaluateTests(unittest.TestCase):
    def test_parse_checks(self):
        checks = run.parse_checks("noise\n@@CHECK REQ-demo-01.x PASS value=1.5 ok\n@@CHECK b FAIL\n")
        self.assertEqual([(c["name"], c["ok"], c["value"]) for c in checks],
                         [("REQ-demo-01.x", True, 1.5), ("b", False, None)])

    def test_pass(self):
        ok, count, _ = run.evaluate(GOOD, 0, run.parse_checks("@@CHECK REQ-demo-01 PASS"), None)
        self.assertTrue(ok)
        self.assertEqual(count, 1)

    def test_failed_check_or_exit_code(self):
        self.assertFalse(run.evaluate(GOOD, 0, run.parse_checks("@@CHECK REQ-demo-01 FAIL"), None)[0])
        self.assertFalse(run.evaluate(GOOD, 2, run.parse_checks("@@CHECK REQ-demo-01 PASS"), None)[0])

    def test_no_checks_fails_unless_exit_only(self):
        sp = dict(GOOD, req_ids=[])
        self.assertFalse(run.evaluate(sp, 0, [], None)[0])
        self.assertTrue(run.evaluate(dict(sp, limits={"exit_only": True}), 0, [], None)[0])

    def test_value_limits(self):
        sp = dict(GOOD, limits={"values": {"REQ-demo-01": {"min": 0, "max": 2}}})
        self.assertFalse(run.evaluate(sp, 0, run.parse_checks("@@CHECK REQ-demo-01 PASS value=3"), None)[0])
        self.assertTrue(run.evaluate(sp, 0, run.parse_checks("@@CHECK REQ-demo-01 PASS value=1"), None)[0])

    def test_listed_req_must_be_checked(self):
        ok, _, reasons = run.evaluate(GOOD, 0, run.parse_checks("@@CHECK other PASS"), None)
        self.assertFalse(ok)
        self.assertIn("REQ-demo-01 listed but not checked", reasons)

    def test_check_count_regression(self):
        ok, _, reasons = run.evaluate(GOOD, 0, run.parse_checks("@@CHECK REQ-demo-01 PASS"), 2)
        self.assertFalse(ok)
        self.assertTrue(any("regression" in r for r in reasons))


class EndToEndTests(unittest.TestCase):
    def run_main(self, root, *args):
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            return run.main(["--root", str(root), *args])

    def test_record_then_regression_fails(self):
        two = dict(GOOD, command="printf '@@CHECK REQ-demo-01.a PASS\\n@@CHECK REQ-demo-01.b PASS\\n'")
        with tempfile.TemporaryDirectory() as tmp:
            root = make_root(tmp, [two], ["REQ-demo-01"])
            self.assertEqual(self.run_main(root, "--set", "full", "--record"), 0)
            state = json.loads((root / "verif" / "state" / "last_pass.json").read_text())
            self.assertEqual(state, {"rtl.demo.a": 2})
            results = json.loads((root / "build" / "verif" / "full" / "results.json").read_text())
            self.assertEqual(results["summary"]["passed"], 1)
            self.assertTrue((root / "build" / "verif" / "full" / "summary.md").exists())
            manifest(root / "verif", [GOOD])  # now reports one check instead of two
            self.assertEqual(self.run_main(root, "--set", "quick"), 1)

    def test_uncovered_req_fails_build(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = make_root(tmp, [GOOD], ["REQ-demo-01", "REQ-demo-02"])
            self.assertEqual(self.run_main(root, "--set", "quick"), 1)

    def test_filtered_run_preserves_full_set_evidence(self):
        slow = dict(GOOD, id="rtl.demo.slow", set="full", command="exit 1")
        with tempfile.TemporaryDirectory() as tmp:
            root = make_root(tmp, [GOOD, slow], ["REQ-demo-01"])
            self.assertEqual(self.run_main(root, "--set", "full"), 1)
            evidence = root / "build" / "verif" / "full"
            before = {p.name: p.read_text() for p in evidence.iterdir() if p.is_file()}
            self.assertEqual(self.run_main(root, "--set", "full", "--only", GOOD["id"]), 0)
            self.assertEqual({p.name: p.read_text() for p in evidence.iterdir() if p.is_file()}, before)
            selected = json.loads((evidence / "selected" / "results.json").read_text())
            self.assertEqual(selected["requested_ids"], [GOOD["id"]])
            self.assertEqual(selected["summary"], {"total": 1, "passed": 1, "failed": 0})

    def test_only_rejects_points_outside_set_even_alongside_valid_points(self):
        slow = dict(GOOD, id="rtl.demo.slow", set="full")
        with tempfile.TemporaryDirectory() as tmp:
            root = make_root(tmp, [GOOD, slow], ["REQ-demo-01"])
            for ids in ([slow["id"]], [GOOD["id"], slow["id"]]):
                with self.subTest(ids=ids):
                    self.assertEqual(self.run_main(root, "--set", "quick", "--only", *ids), 1)
                    self.assertFalse((root / "build" / "verif").exists())

    def test_empty_set_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = make_root(tmp, [], [])
            self.assertEqual(self.run_main(root, "--set", "full"), 1)

    def test_quick_skips_full_only_points(self):
        slow = dict(GOOD, id="rtl.demo.slow", set="full", command="exit 1")
        with tempfile.TemporaryDirectory() as tmp:
            root = make_root(tmp, [GOOD, slow], ["REQ-demo-01"])
            self.assertEqual(self.run_main(root, "--set", "quick"), 0)
            self.assertEqual(self.run_main(root, "--set", "full"), 1)


class CheckResult(unittest.TextTestResult):
    def addSuccess(self, test):
        super().addSuccess(test)
        print(f"@@CHECK runner.{test._testMethodName} PASS")

    def addFailure(self, test, err):
        super().addFailure(test, err)
        print(f"@@CHECK runner.{test._testMethodName} FAIL")

    def addError(self, test, err):
        super().addError(test, err)
        print(f"@@CHECK runner.{test._testMethodName} FAIL")


if __name__ == "__main__":
    suite = unittest.defaultTestLoader.loadTestsFromModule(sys.modules[__name__])
    result = unittest.TextTestRunner(resultclass=CheckResult, stream=sys.stderr, verbosity=0).run(suite)
    sys.exit(0 if result.wasSuccessful() else 1)
