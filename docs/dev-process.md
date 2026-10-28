# Dev Process: Agents, Decisions, Plans, Dashboard, rev A

Rev A, 2026-10-28. Companion to repo-structure.md and bootstrap.md.

## Phasing (decided 2026-10-26)
Building all of this now would compete with ~30 days of RTL and layout. So:

**Now (week 1, about a day of setup):**
- Repo skeleton, Makefile, pinned container, regmap.yaml + generator
- `verif/simpoints.yaml` with human-owned limits; golden vectors from a small Python model
- Decision files (`docs/decisions/D-*.md`) + generated LOG.md; plan.md with the freeze table
- Contracts for the first blocks; verifier/implementer split run by hand in two sparse worktrees (see 1b)
- CLAUDE.md rules: protected paths, kill/reset rules, escalation triggers
- Pre-commit hook blocking agent edits to protected paths
- Agents run interactively in Claude Code, one task at a time, GitHub Issues as the task list
- Branch protection on main with the `build/full` status, posted after a manual or scripted `make full` run

**December (post-tapeout, against FPGA HIL and firmware work):**
- `orchestrator/run.py`, the Haiku/Opus/Fable escalation ladder and its packaging
- Task attempt-log files, CONTEXT.md generation, living-plan/revision tooling
- Status-branch dashboard and build summaries
- Automated tt/ release PRs and machine accounts

If the AI-built core work runs ahead of schedule, pull December items forward in this order: (1) contract triage routing, (2) build summaries + dashboard, (3) the full orchestrator and ladder. Never at the expense of an 11-xx gate.

Everything below describes the full December system.

Goal: write a plan, let agents implement it, and only hear about it when a human decision or PR review is needed. Every choice the agents make is recorded so Blake, Calvin, their agents and future reviewers can follow it.

---

## 1. Agent roles and models

All roles run locally in Claude Code headless mode (`claude -p --model <m> --max-turns <n>`), started by `orchestrator/run.py`. Each role starts as a fresh session with only the files it needs, so no role inherits another's blind spots.

| Role | Model | Job |
|---|---|---|
| Planner | Opus | Reads the current plan rev, decision log and CONTEXT.md. Breaks a plan section into tasks (`docs/ai/tasks/T-NNNN.md`), each with acceptance sim points. Writes no code. |
| Worker (implementer) | Haiku | Implements one task in its own sparse worktree from the contract only. Runs lint and the verifier's tests as a black box. Logs every attempt in the task file. |
| Verifier | Opus | Writes testbenches and assertions from the contract only (see 1b). |
| Triage | Opus (fresh) | Decides whether a failure is IMPL, TEST, CONTRACT or ENV and routes it (see 1b). |
| Checker | Opus | Verifies each finished task: diff vs task + plan + active decisions, sim points actually exercised, no edits to protected paths. Pass marks the task done; reject counts as a failed attempt. |
| Reviewer | Opus | Reviews the whole PR once its tasks are done: correctness, style, plan conformance. |
| Adversary | Opus (fresh session, no implementer context) | Tries to break the PR: spec violations, reset/CDC (clock domain crossing) bugs, untested paths, sim-point gaps, area/timing risk, wrong assumptions vs the decision log. |
| Escalation solver | Opus, then Fable | Takes over a stuck task with the full attempt history (see ladder). |

- Exact model IDs live in `orchestrator/config.yaml` so swapping models later is a one-line change.
- **FPGA debug:** any role may use the AMD agent plugin + MCP server to program the SCU35 and read ILA captures while debugging, but only `make hil` results count as sim point results.
- Agents never merge PRs, never edit `tt/`, `ip/`, generated regmap files, contracts (`docs/contracts/`), golden vectors (`hil/vectors/`) or sim limits, and never change an accepted decision on their own. Testbenches are written only by the verifier role and RTL only by the implementer role (see 1b).
- Enforced by sparse worktrees + a pre-commit hook per role that rejects diffs outside that role's paths, not just by CLAUDE.md wording.
- The results include an assertion/check count per sim point. If a run reports fewer checks than the last pass, the checker rejects it even if everything is green.
- PR approval isn't required (decided 2026-10-26: the PR gate is mostly a formality). The required check is `build/full`; self-approved or unapproved merges are fine.

## 1b. Contract-based verification (decided 2026-10-26)

Two agents build each block from the same contract without seeing each other's work. One writes the tests, the other writes the RTL. Then they're run together and a third agent decides who was wrong. A testbench written by the same agent that wrote the RTL tends to test what the RTL does, not what it should do; this splits those.

### The contract (`docs/contracts/<block>.md` + `<block>.yaml`)
- **Interface:** ports, widths, clock/reset behaviour, latency in cycles, register fields used.
- **Requirements:** `REQ-<block>-NN`, each one testable: conditions, expected behaviour, tolerance/limit. Sim point limits come from here.
- **Out of scope:** what the block explicitly does not do.
- Drafted by Opus from the plan and architecture; **approved by a human** (Blake or Calvin) before any code. After approval, changing it means a decision record.

### Roles
| Role | Model | Sees | Writes | Can't see |
|---|---|---|---|---|
| Verifier | Opus | contract, Python reference model | `rtl/tb/<block>/`, assertions, golden-vector hooks, sim point entries (limits copied from the contract) | `rtl/src/` |
| Implementer | Haiku (escalation ladder) | contract, lint | `rtl/src/<block>/` | `rtl/tb/`, `hil/vectors/` |
| Integrator | orchestrator (no model) | both | nothing; runs TB against RTL | n/a |
| Triage | Opus, fresh session | contract, failing REQ, both sources, log/waveform excerpt | a verdict | n/a |

- **Isolation is physical, not just a rule:** each role works in a sparse-checkout worktree that doesn't contain the other side's directory, plus Claude Code permission deny rules on those paths.
- The implementer can run the verifier's tests as a black box: it gets pass/fail per `REQ` with expected vs actual and the time, never the testbench source.

### Run together, then route the failure
On each failing `REQ`, triage returns one verdict and must quote the contract text that supports it:

| Verdict | Meaning | Routed to | Gets |
|---|---|---|---|
| IMPL | RTL violates the contract | Implementer | failure report: REQ, stimulus summary, expected vs actual, trace excerpt (no TB source) |
| TEST | Test checks something the contract doesn't say, or checks it wrong | Verifier | failure report + RTL behaviour trace (no RTL source) |
| CONTRACT | Contract is ambiguous, contradictory or infeasible | Human (`needs:decision`) | both sides' interpretations + options |
| ENV | Tool, flow or script problem | fix task for the build scripts | log |

- **Ping-pong rule:** if the same `REQ` bounces IMPL -> TEST -> IMPL (or the reverse) twice, triage must call it CONTRACT and a human decides.
- Attempts are counted per task, per side. The implementer side follows the Haiku -> Opus -> Fable ladder; the verifier side starts at Opus.

### Why the verifier can't game it either
- Every `REQ` must map to at least one check (coverage report per contract). A missing REQ fails the build.
- Removing or loosening a check needs a TEST verdict from triage that quotes the contract, so it shows up in the PR.
- Check-count regression rule still applies (fewer checks than last pass = reject).
- Humans own the contract and the limits. Agents own the code on their side.
- December add-on: **mutation testing**. Inject small bugs into the RTL automatically and confirm the verifier's tests catch them; the kill rate goes on the dashboard as a measure of test strength.

### Phasing
- **Now:** run it by hand with two Claude Code sessions in two sparse worktrees (verifier, implementer), `make` to integrate, and a third fresh session for triage when something fails.
- **December:** the orchestrator automates the routing.

The same pattern applies to analog: the contract holds the spec (e.g. ENOB, settling, offset), Calvin's sims are the verifier side, and the schematic is the implementation side.

## 2. Escalation ladder (no spinning)

An **attempt** is one distinct approach that was implemented and then failed its checks (`make` target, checker reject, or full build). **Attempts are counted per task**, not per sim point: one approach that fails three sim points is one attempt. Each attempt is logged in the task file with: approach, hypothesis, what ran, result. Retrying the same approach is not allowed: the checker rejects it, **and the rejection still counts as an attempt** (otherwise a loop of near-duplicates never ends).

| Level | Who | Attempts | On failure |
|---|---|---|---|
| L1 | Haiku worker | 4 | escalate to L2 |
| L2 | Opus solver | 3 | escalate to L3 |
| L3 | Fable solver | 3 | escalate to L4 |
| L4 | Human | n/a | escalation doc + ping |

- Each level gets the full attempt log from the levels below and must try something not already tried.
- **Full-build and PR-stage failures start at L2 (Opus).** A failure in `make full` or a blocking finding from the reviewer/adversary has already got past `make quick` and the checker, so Haiku is skipped. The fix task starts at L2 with 3 Opus attempts, then L3, then L4.
- **Fable is manual-start (decided).** When L2 fails, the orchestrator tees up everything Fable needs and labels the task `ready:fable`, then waits. Blake reviews the package and starts the run himself (`orchestrator run --task T-NNNN --level fable`). Until then the task shows red on the dashboard.
- **Fable package** (`docs/escalations/E-NNNN-<slug>.md`, status `ready:fable`): problem statement, failing sim points with measured vs limit values, full attempt log from L1/L2 with why each approach failed, root-cause findings so far, relevant files and log excerpts, active decisions and "Keep in mind" lines in scope, and a suggested starting direction. The same doc carries forward to L4 if Fable also fails.
- At L4 the orchestrator writes `docs/escalations/E-NNNN-<slug>.md` and opens a GitHub issue labeled `needs:human` that links it (with `gh`, Blake's local login), which sends the ping.
- While a task is escalated, the orchestrator keeps working on other unblocked tasks.
- **Skip the ladder and go straight to a human** for decision-type problems, not technical failures:
  - plan is ambiguous or contradicts the spec, pinout or regmap
  - change touches pinout, regmap addresses, gate-drive pins, safety/fault logic, `tt/` or `ip/`
  - a sim point limit would need to change to pass
  - analog sizing or layout geometry changes (AI may run sims and triage DRC/LVS; Calvin decides)
  - the fix would contradict an accepted decision
- **Usage limits.** If the subscription limit is hit, the orchestrator pauses, marks affected items gray ("paused: usage limit") and resumes later. A pause does not count as an attempt.

### Escalation doc (`docs/escalations/E-<issue#>-<slug>.md`)
```
id: E-31                # GitHub issue number, unique across both machines
task: T-0042            status: open | resolved
raised: 2026-11-04      level reached: L3 (fable)
## Problem               one paragraph, plus the failing sim points
## Attempts              table: level, model, approach, result (links to task attempt log)
## What we know          root-cause findings so far
## Options               2-3 options with trade-offs
## Recommendation        the agent's pick and why
## Resolution            filled in by the human; links the decision record if one is created
```

## 3. Task files (`docs/ai/tasks/T-<issue#>-<slug>.md`)

IDs come from GitHub issue numbers (tasks, escalations) or dates (decisions, deviations), so two machines never hand out the same number.
```
---
id: T-42                # GitHub issue number
title: DPWM dead-time insertion
plan: plan-revA §4.2
owner: blake            # CODEOWNERS area
status: done            # todo | in_progress | checking | done | blocked | escalated
level: L1               # current ladder level
attempts: {haiku: 2, opus: 0, fable: 0}
acceptance: [rtl.dpwm.deadtime, rtl.dpwm.min_pulse]
decisions: [D-0007]     # decisions this task relies on
pr: 18
---
## Attempt log
### A1 haiku 2026-11-02
approach: counter-based dead time in the dpwm output stage
result: FAIL rtl.dpwm.deadtime (glitch at duty=0)
### A2 haiku 2026-11-02
approach: gate dead time on registered edge detect, clamp duty=0
result: PASS; checker PASS
```
- The planner creates tasks, workers append to the attempt log, the checker sets `done`.
- Task files are committed with the PR that implements them, so the history of how something was built stays with the code.

## 4. Decision log

Two layers in `docs/decisions/`:

**`LOG.md`** is the index, one row per decision, newest at the bottom. It is **generated** by `make decisions-log` from the D-files, never hand-edited, so concurrent PRs don't conflict on it. A change of mind is a new D-file that supersedes the old one.
```
| ID | Date | Title | Status | Scope | By | Supersedes |
|----|------|-------|--------|-------|----|------------|
| D-0001 | 2026-10-26 | Main repo private, tt/ public submodule | accepted | repo | Blake | |
| D-0002 | 2026-10-26 | No AI secrets in GitHub; agents run locally | accepted | process | Blake | |
| D-0007 | 2026-11-03 | DPWM dead time fixed at 4 clk, not programmable | accepted | rtl/dpwm | agent (Opus), approved Blake | |
| D-0012 | 2026-11-20 | DPWM dead time programmable 2-8 clk | accepted | rtl/dpwm | Blake | D-0007 |
```

**`D-YYYYMMDD-<slug>.md`** holds the justification (date-based IDs avoid collisions between machines):
```
id: D-20261103-dpwm-deadtime    status: proposed | accepted | superseded | rejected
date / author (human, or agent + model) / approver
scope: which blocks/dirs this constrains
## Context              what forced the choice
## Decision             one or two sentences
## Alternatives         what else was considered and why not
## Justification        the reasoning, with numbers or sim results where possible
## Keep in mind         constraints this creates for later work (agents check these)
## Links                plan section, tasks, PRs, escalations
## Superseded by        filled in if replaced
```

Rules:
- **Agents may record implementation decisions** inside a task's scope (for example, a FIFO depth that meets the sim points) as `accepted`, author = agent + model. These show in the PR so the human sees them at review.
- **Design decisions** (interfaces, architecture, anything in the "straight to human" list) are written as `proposed` and need Blake or Calvin to accept.
- Changing an accepted decision always means a new record that supersedes it. The old record stays and gets a "Superseded by" link.
- The reviewer and adversary check every PR against the "Keep in mind" lines of the active decisions in its scope.
- `docs/decisions/` has both Blake and Calvin as CODEOWNERS, so either of them sees every decision change.

## 5. Plan documents (`docs/plan/`)

| File | Role | Changes |
|---|---|---|
| `plan-revA.md` | Formal plan: milestones, scope, architecture, acceptance sim points per milestone | Frozen once approved. Never edited. |
| `living-plan.md` | Current state against the active rev: milestone status, deviations, roadblocks, what's next | Updated by agents and humans every PR. |
| `plan-revB.md`, ... | Next formal revision | Cut when needed, approved by a human. |

Each deviation is its own file in `docs/plan/deviations/DEV-YYYYMMDD-<slug>.md`, so concurrent PRs don't fight over one table. `living-plan.md` keeps the milestone summary and a generated deviations table. Example row:
```
| DEV-004 | 2026-11-12 | M3 harden | Core over area budget by 18%; dropped PUF block to stretch goal | D-0015 | M3 +3 days |
```
Cut a new plan revision when any of these happens:
- a deviation changes scope, architecture, pinout or a milestone date
- about 5 deviations have piled up against the current rev
- an L4 escalation is resolved with a direction change

The planner drafts `plan-revB.md` (rev A plus the deviations folded in, with a changelog at the top). A human approves it and the living plan resets against rev B. Old revs stay for the record.

## 6. Agent memory between sessions and between people

`make context` generates `docs/ai/CONTEXT.md` **locally at the start of every agent run** (gitignored, so it never conflicts or goes stale in git). Its header carries the generation time and the main commit it was built from. Every agent reads it first, and it's how Blake's and Calvin's agents stay aligned across a handoff. It contains:
- active plan rev + living-plan summary (current milestone, open deviations)
- all accepted decisions in one line each, plus their "Keep in mind" lines
- open escalations and `needs:human` items
- task status summary for the area the agent is working in

Because it's built from main at start-up, agents on either machine see the same picture as long as they've pulled.

## 7. PR lifecycle
```
1. Planner (Opus) turns a plan section into tasks; opens a draft PR with the task list
2. Per task: Worker (Haiku) implements -> make quick -> Checker (Opus)
   (fail -> ladder: Haiku x4 -> Opus x3 -> Fable x3 [Blake starts] -> human)
3. All tasks done -> Reviewer (Opus) + Adversary (fresh Opus)
   blocking findings -> fix tasks starting at L2: Opus x3 -> Fable x3 [Blake starts] -> human
4. Clean review -> make full on Blake's PC, result posted as build/full status
   fail -> Opus triages, creates fix tasks starting at L2 (same ladder as step 3)
5. Green -> run summary written (docs/ai/runs/PR-n.md), dashboard updated,
   PR marked ready, human pinged
6. Human reviews and merges -> context + dashboard regenerated
```

## 8. Dashboard

### Where it lives
- `DASHBOARD.md` on the `status` branch, linked from the top of the README. GitHub renders it, it's visible to everyone with repo access, and dashboard updates never clutter `main`.
- `make dashboard` regenerates it after every build, merge, escalation or decision change. The orchestrator pushes it.
- The header shows when it was generated and from which main commit. If it's more than 24 h old (e.g. Blake's PC was off), the header turns gray with a "stale" note so nobody trusts old greens.
- `data/status.json` holds the same data in machine-readable form, for a richer HTML view later if wanted.

### Traffic lights
| Light | Meaning |
|---|---|
| Green | Done and passing on current sources |
| Yellow | In progress or still has work to do |
| Red | Failing, blocked, or needs a human |
| Gray | Unknown: not run yet, not defined yet, stale (inputs changed since the last pass), or paused |

- **Staleness.** Each sim point lists its input files. If any input changed since its last pass, the result goes gray until it's re-run. Green always means passing on today's code.
- **Rollup.** A parent takes its worst child, in the order red > yellow > gray > green.
- **Progress.** Percent of items green, overall and per milestone. Done means every row is green.

### Layout (example)
```
# ttsky26d-psu dashboard
Updated 2026-11-14 21:05 | main @ 3f2a91c | plan rev A (4 deviations) | TT deadline: <date> (NN days)
Overall: 🟡 61% green | 2 need attention

## Needs attention
🔴 E-0007  DPWM min-pulse fails at duty=1 after Fable x3      -> docs/escalations/E-0007.md
🔴 PR #22  build/full failed: lvs (2 net mismatches)          -> builds/B-0041-a91c3f2.md
🟡 D-0016  proposed: drop PUF to stretch goal (needs accept)   -> docs/decisions/D-0016.md

## Milestones
| Milestone            | Status | Green | Notes |
|----------------------|--------|-------|-------|
| M1 RTL blocks        | 🟢 | 9/9   | |
| M2 HIL closed loop   | 🟡 | 5/7   | load-step test in progress |
| M3 Harden digital    | 🔴 | 2/5   | area over budget, see DEV-004 |
| M4 Analog SAR        | 🟡 | 6/11  | corners pending |
| M5 Layout + DRC/LVS  | ⚪ | 0/6   | not started |
| M6 TT precheck       | ⚪ | 0/2   | |

## Sim points (by area)
| Area    | 🟢 | 🟡 | 🔴 | ⚪ | Last run |
| rtl     | 31 | 2  | 1  | 0  | B-0041 |
| analog  | 12 | 4  | 0  | 9  | B-0040 |
...      (each area links to a full per-point table)

## Tasks
| Status | Count | |  in progress: T-0051, T-0053 | escalated: T-0042

## Recent builds
| Build  | When        | Trigger | Commit  | Result | Delta              | Notes |
| B-0041 | 11-14 20:10 | PR #22  | a91c3f2 | 🔴     | lvs newly failing  | agent: net rename in dpwm |
| B-0040 | 11-14 15:02 | PR #21  | 77b0e1d | 🟢     | +3 fixed           | |

## Recent decisions        last 5 from LOG.md
## Start here              architecture.md, living-plan.md, decision LOG.md, how to run make quick
```

### Build summaries (`builds/B-NNNN-<sha7>.md` on the status branch)
- Trigger (PR or manual), commit, start time, duration, who/what ran it
- Per sim point: pass/fail/stale and the measured value vs its limit
- Delta from the previous build: newly failing, newly fixed
- Agent notes: triage of failures, root-cause guess, fix task created
- The last lines of each failing step's log; the full log stays on Blake's PC at `~/ttbuilds/B-NNNN/`

---

## Decided (2026-10-26)
- Fable is manual-start: the orchestrator prepares the package, Blake kicks it off.
- Full-build and PR review failures go straight to Opus (L2).
- Attempt limits count per task, not per sim point.

- Dashboard starts as Markdown on the status branch; an HTML view from `status.json` only if Markdown gets limiting.
