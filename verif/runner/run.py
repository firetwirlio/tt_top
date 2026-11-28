#!/usr/bin/env python3
"""Sim-point runner: runs the quick or full set from verif/simpoints.yaml.

    verif/runner/run.py --set quick|full [--only ID ...] [--record] [--list]

Before running anything it checks the manifest schema and contract coverage: every
REQ-<block>-NN in docs/contracts/*.yaml (except TEMPLATE.yaml) must be listed by at
least one sim point, and every req_id a sim point lists must exist in a contract.
Draft contracts (docs/ai/contract-drafts/*.yaml) also define REQ ids that sim points may
list, but a draft REQ without a sim point is not an error until the contract is approved.

Check protocol. A sim point's command reports each check on its own output line:

    @@CHECK <name> PASS|FAIL [value=<number>] [free text]

A check whose name starts with a REQ id (REQ-dpwm-01, REQ-dpwm-01.duty0, ...) counts
toward that REQ. A sim point passes when the command exits 0 and:
  - it reported at least one check (or limits.exit_only is true: exit code = 1 check),
  - no check failed,
  - every value limit in limits.values ({name: {min, max}}) holds,
  - every req_id it lists was covered by at least one check,
  - it reported at least limits.min_checks checks, and
  - it reported no fewer checks than its last recorded pass (verif/state/last_pass.json).

Writes results.json and summary.md to build/verif/<set>/ (logs in logs/).
Filtered --only runs write their reports and logs in <set>/selected/. With --record,
passing sim points update last_pass.json (check counts only, so the file only changes
when a count changes). Exit status 1 if anything failed.
"""
import argparse
import datetime
import fnmatch
import json
import os
import pathlib
import re
import subprocess
import sys
import time

import yaml

ROOT = pathlib.Path(__file__).resolve().parents[2]
REQUIRED = ("id", "block", "req_ids", "tool", "command", "limits", "runtime_est", "inputs", "set", "owner")
SETS = ("quick", "full")
OWNERS = ("blake", "calvin", "both")
LIMIT_KEYS = ("exit_only", "min_checks", "values")
ID_RE = re.compile(r"^[a-z0-9][a-z0-9_.-]*$")
REQ_RE = re.compile(r"^REQ-[a-z0-9_]+-\d{2,}$")
CHECK_RE = re.compile(r"^@@CHECK\s+(\S+)\s+(PASS|FAIL)\b(.*)$")
VALUE_RE = re.compile(r"\bvalue=([-+0-9.eE]+)")
RUNTIME_RE = re.compile(r"^(\d+(?:\.\d+)?)\s*(s|m|h)$")


class ManifestError(Exception):
    pass


def parse_runtime(text):
    m = RUNTIME_RE.match(str(text).strip())
    if not m:
        raise ManifestError(f"runtime_est {text!r} must look like 30s, 5m or 2h")
    return float(m.group(1)) * {"s": 1, "m": 60, "h": 3600}[m.group(2)]


def load_manifest(path):
    data = yaml.safe_load(pathlib.Path(path).read_text()) or {}
    points = data.get("simpoints") or []
    errors, seen = [], set()
    for i, sp in enumerate(points):
        where = sp.get("id", f"entry {i}") if isinstance(sp, dict) else f"entry {i}"
        if not isinstance(sp, dict):
            errors.append(f"{where}: not a mapping")
            continue
        missing = [k for k in REQUIRED if k not in sp]
        if missing:
            errors.append(f"{where}: missing {', '.join(missing)}")
            continue
        extra = sorted(set(sp) - set(REQUIRED))
        if extra:
            errors.append(f"{where}: unknown keys {', '.join(extra)}")
        if not isinstance(sp["id"], str) or not ID_RE.match(sp["id"]):
            errors.append(f"{where}: id must be lower-case dotted (e.g. rtl.dpwm.deadtime)")
        if sp["id"] in seen:
            errors.append(f"{where}: duplicate id")
        seen.add(sp["id"])
        if sp["set"] not in SETS:
            errors.append(f"{where}: set must be quick or full")
        if sp["owner"] not in OWNERS:
            errors.append(f"{where}: owner must be one of {', '.join(OWNERS)}")
        if not isinstance(sp["req_ids"], list) or any(not REQ_RE.match(str(r)) for r in sp["req_ids"]):
            errors.append(f"{where}: req_ids must be a list of REQ-<block>-NN")
        if not isinstance(sp["inputs"], list):
            errors.append(f"{where}: inputs must be a list of globs")
        if not isinstance(sp["command"], str) or not sp["command"].strip():
            errors.append(f"{where}: command must be a non-empty string")
        lim = sp["limits"]
        if lim is None:
            lim = sp["limits"] = {}
        if not isinstance(lim, dict):
            errors.append(f"{where}: limits must be a mapping")
        else:
            bad = sorted(set(lim) - set(LIMIT_KEYS))
            if bad:
                errors.append(f"{where}: unknown limits keys {', '.join(bad)}")
            for name, rng in (lim.get("values") or {}).items():
                if not isinstance(rng, dict) or not set(rng) <= {"min", "max"} or not rng:
                    errors.append(f"{where}: limits.values.{name} must be {{min, max}}")
        try:
            parse_runtime(sp["runtime_est"])
        except ManifestError as e:
            errors.append(f"{where}: {e}")
    if errors:
        raise ManifestError("\n".join(errors))
    return points


def contract_reqs(contracts_dir):
    """REQ ids defined by every contract yaml except the template."""
    reqs = {}
    for path in sorted(pathlib.Path(contracts_dir).glob("*.yaml")):
        if path.name.upper().startswith("TEMPLATE"):
            continue
        data = yaml.safe_load(path.read_text()) or {}
        for req in data.get("requirements") or []:
            rid = req.get("id") if isinstance(req, dict) else None
            if not rid or not REQ_RE.match(rid):
                raise ManifestError(f"{path.name}: requirement id {rid!r} is not REQ-<block>-NN")
            if rid in reqs:
                raise ManifestError(f"{rid} defined in both {reqs[rid]} and {path.name}")
            reqs[rid] = path.name
    return reqs


def coverage_errors(points, reqs, draft_reqs=None):
    """reqs: approved contracts (all must be covered); draft_reqs: drafts (may be listed)."""
    draft_reqs = draft_reqs or {}
    listed = {r for sp in points for r in sp["req_ids"]}
    errors = [f"{r} defined in both {reqs[r]} and draft {draft_reqs[r]}"
              for r in sorted(set(reqs) & set(draft_reqs))]
    errors += [f"{r} ({reqs[r]}) has no sim point" for r in sorted(set(reqs) - listed)]
    known = set(reqs) | set(draft_reqs)
    errors += [f"{r} is listed by a sim point but no contract defines it" for r in sorted(listed - known)]
    return errors


def parse_checks(output):
    checks = []
    for line in output.splitlines():
        m = CHECK_RE.match(line.strip())
        if m:
            v = VALUE_RE.search(m.group(3))
            checks.append({"name": m.group(1), "ok": m.group(2) == "PASS", "value": float(v.group(1)) if v else None})
    return checks


def evaluate(sp, returncode, checks, last_count, timed_out=False):
    """Return (passed, check_count, reasons) for one sim point run."""
    lim = sp["limits"] or {}
    reasons = []
    count = len(checks)
    if timed_out:
        reasons.append("timed out")
    if returncode != 0:
        reasons.append(f"exit code {returncode}")
    if count == 0:
        if lim.get("exit_only"):
            count = 1
        else:
            reasons.append("reported no @@CHECK lines")
    reasons += [f"check {c['name']} FAIL" for c in checks if not c["ok"]]
    for name, rng in (lim.get("values") or {}).items():
        vals = [c["value"] for c in checks if c["name"] == name and c["value"] is not None]
        if not vals:
            reasons.append(f"limit {name}: no value reported")
            continue
        for v in vals:
            if "min" in rng and v < rng["min"]:
                reasons.append(f"limit {name}: {v} < min {rng['min']}")
            if "max" in rng and v > rng["max"]:
                reasons.append(f"limit {name}: {v} > max {rng['max']}")
    if not lim.get("exit_only"):
        for rid in sp["req_ids"]:
            if not any(c["name"] == rid or c["name"].startswith(rid + ".") for c in checks):
                reasons.append(f"{rid} listed but not checked")
    if lim.get("min_checks") and count < lim["min_checks"]:
        reasons.append(f"{count} checks < min_checks {lim['min_checks']}")
    if last_count is not None and count < last_count:
        reasons.append(f"check-count regression: {count} < last pass {last_count}")
    return not reasons, count, reasons


def run_point(sp, root, logdir):
    timeout = max(60.0, 10 * parse_runtime(sp["runtime_est"]))
    log = logdir / f"{sp['id']}.log"
    start = time.monotonic()
    timed_out = False
    try:
        proc = subprocess.run(sp["command"], shell=True, cwd=root, capture_output=True, text=True,
                              timeout=timeout, executable="/bin/bash")
        output, rc = proc.stdout + proc.stderr, proc.returncode
    except subprocess.TimeoutExpired as e:
        output = (e.stdout or b"").decode(errors="replace") if isinstance(e.stdout, bytes) else (e.stdout or "")
        rc, timed_out = -1, True
    log.write_text(output)
    return rc, output, time.monotonic() - start, timed_out


def git_sha(root):
    try:
        return subprocess.run(["git", "rev-parse", "--short", "HEAD"], cwd=root, capture_output=True,
                              text=True).stdout.strip()
    except OSError:
        return ""


def match_inputs(sp, root):
    """Files matching the sim point's input globs (recorded for staleness tracking)."""
    files = subprocess.run(["git", "ls-files"], cwd=root, capture_output=True, text=True).stdout.split()
    return sorted({f for f in files for g in sp["inputs"] if fnmatch.fnmatch(f, g)})


def write_reports(outdir, set_name, results, coverage, sha, requested_ids):
    passed = sum(r["status"] == "PASS" for r in results)
    report = {
        "set": set_name,
        "requested_ids": requested_ids,
        "commit": sha,
        "generated": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds"),
        "coverage_errors": coverage,
        "summary": {"total": len(results), "passed": passed, "failed": len(results) - passed},
        "simpoints": results,
    }
    (outdir / "results.json").write_text(json.dumps(report, indent=2) + "\n")
    lines = [
        f"# Sim points: {set_name}" + (" (selected points)" if requested_ids else ""),
        "",
        f"Commit {sha or 'unknown'} | {passed}/{len(results)} passed | generated {report['generated']}",
        "",
    ]
    if coverage:
        lines += ["## Contract coverage errors", ""] + [f"- {e}" for e in coverage] + [""]
    lines += ["| Sim point | Owner | Result | Checks | Time (s) | Notes |", "|---|---|---|---|---|---|"]
    for r in results:
        notes = "; ".join(r["reasons"]).replace("|", "/")
        lines.append(f"| {r['id']} | {r['owner']} | {r['status']} | {r['checks']} | {r['seconds']:.1f} | {notes} |")
    (outdir / "summary.md").write_text("\n".join(lines) + "\n")


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--set", choices=SETS, default="quick")
    ap.add_argument("--only", nargs="+", metavar="ID", help="run only these sim point ids")
    ap.add_argument("--record", action="store_true", help="update last_pass.json for passing sim points")
    ap.add_argument("--list", action="store_true", help="list the selected sim points and exit")
    ap.add_argument("--root", type=pathlib.Path, default=ROOT)
    args = ap.parse_args(argv)

    root = args.root.resolve()
    manifest = root / "verif" / "simpoints.yaml"
    state = root / "verif" / "state" / "last_pass.json"
    outdir = root / "build" / "verif" / args.set

    try:
        points = load_manifest(manifest)
        coverage = coverage_errors(points, contract_reqs(root / "docs" / "contracts"),
                                   contract_reqs(root / "docs" / "ai" / "contract-drafts"))
    except (ManifestError, yaml.YAMLError) as e:
        print(f"runner: {e}", file=sys.stderr)
        return 1

    selected = [sp for sp in points if args.set == "full" or sp["set"] == "quick"]
    if args.only:
        unknown = set(args.only) - {sp["id"] for sp in points}
        if unknown:
            print(f"runner: unknown sim point(s): {', '.join(sorted(unknown))}", file=sys.stderr)
            return 1
        outside = set(args.only) - {sp["id"] for sp in selected}
        if outside:
            print(f"runner: requested sim point(s) outside {args.set}: {', '.join(sorted(outside))}",
                  file=sys.stderr)
            return 1
        selected = [sp for sp in selected if sp["id"] in args.only]
        outdir = outdir / "selected"
    if not selected:
        print(f"runner: no sim points in {args.set}", file=sys.stderr)
        return 1
    if args.list:
        for sp in selected:
            print(f"{sp['id']:32} {sp['set']:6} {sp['owner']:7} {sp['command']}")
        return 0

    last = json.loads(state.read_text()) if state.exists() else {}
    (outdir / "logs").mkdir(parents=True, exist_ok=True)
    results = []
    for sp in selected:
        print(f"runner: {sp['id']} ... ", end="", flush=True)
        rc, output, secs, timed_out = run_point(sp, root, outdir / "logs")
        checks = parse_checks(output)
        ok, count, reasons = evaluate(sp, rc, checks, last.get(sp["id"]), timed_out)
        print(f"{'PASS' if ok else 'FAIL'} ({count} checks, {secs:.1f} s)")
        for r in reasons:
            print(f"    {r}")
        results.append({
            "id": sp["id"], "block": sp["block"], "owner": sp["owner"], "tool": sp["tool"],
            "status": "PASS" if ok else "FAIL", "checks": count, "reasons": reasons,
            "seconds": round(secs, 2), "req_ids": sp["req_ids"],
            "inputs": match_inputs(sp, root), "log": os.path.relpath(outdir / "logs" / f"{sp['id']}.log", root),
        })
        if ok and args.record:
            last[sp["id"]] = count

    for e in coverage:
        print(f"runner: coverage: {e}")
    write_reports(outdir, args.set, results, coverage, git_sha(root), args.only)
    if args.record:
        new = json.dumps(dict(sorted(last.items())), indent=2) + "\n"
        if not state.exists() or state.read_text() != new:
            state.parent.mkdir(parents=True, exist_ok=True)
            state.write_text(new)
    failed = sum(r["status"] != "PASS" for r in results)
    print(f"runner: {args.set}: {len(results) - failed}/{len(results)} passed"
          f"{f', {len(coverage)} coverage error(s)' if coverage else ''}; see {os.path.relpath(outdir, root)}/summary.md")
    return 1 if failed or coverage else 0


if __name__ == "__main__":
    sys.exit(main())
