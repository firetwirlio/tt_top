# Bootstrap: Kicking Off the Repo in Claude Code, rev A

Rev A, 2026-10-28. Use this to start the build-out. Companion to plan.md, repo-structure.md, dev-process.md.

## 0. Before the first session (Blake, ~30 min)
- [ ] Create the **private** main repo (e.g. `ttsky26d-psu`) and the **public** submission repo from `TinyTapeout/ttsky-analog-template`. Enable Actions + Pages on the public one.
- [ ] Confirm the $10/mo GitHub plan is **GitHub Pro** (needed for branch protection on the private repo).
- [ ] Build server: Docker, `gh auth login`, git identity, Vivado with Spartan UltraScale+ (SU35P) device support, the AMD agent plugin + MCP server registered in Claude Code, SCU35 on USB (JTAG + UART visible).
- [ ] Pick and pull an iic-osic-tools image tag; note it for `env/`.
- [ ] Invite Calvin (write). Calvin installs Docker + the same image tag + Claude Code on his machine.

## 1. First session prompt (paste into Claude Code in the empty repo)
```
You are bootstrapping the ttsky26d-psu repo. Read these docs first; they are the spec:
docs/plan/plan-revA.md, docs/architecture.md, docs/power-system.md,
docs/repo-structure.md, docs/dev-process.md, docs/bootstrap.md.
(I will paste them into those paths before you start.)

Do the following, then stop and report. Do not write any RTL yet.
1. Create the directory tree from repo-structure.md (skip orchestrator/ and the
   status branch; those are December). Add README.md with a one-paragraph summary
   and "start here" links.
2. Add tt/ as a git submodule pointing at <public tt repo URL>.
3. env/: Dockerfile FROM iic-osic-tools:<tag>; versions.txt listing the image tag,
   Vivado version, AMD plugin/MCP version; scripts/check_env.sh that verifies them.
4. Makefile with every target from repo-structure.md. Targets not built yet must
   fail loudly with "NOT IMPLEMENTED: <target>" (never silently pass).
5. rtl/regmap/regmap.yaml = register map v1 from architecture.md, plus
   scripts/regmap_gen.py that emits a VHDL package, a C header, a Python dict and
   a Markdown table. `make regmap` regenerates and fails on git diff.
6. verif/simpoints.yaml schema (id, block, req_ids, tool, command, limits,
   runtime_est, inputs, quick|full, owner) + verif/runner/ that runs quick or full,
   writes results.json + summary.md, and fails if any REQ in a contract has no
   sim point or if a sim point reports fewer checks than its last pass.
7. docs/decisions/: one D-YYYYMMDD-<slug>.md per entry in the plan's decisions
   log (status accepted, author Blake), plus scripts to generate LOG.md
   (`make decisions-log`).
8. docs/contracts/TEMPLATE.md + TEMPLATE.yaml (interface, REQ-<block>-NN
   requirements with limits, out of scope).
9. Root CLAUDE.md from docs/bootstrap.md section 2; rtl/, analog/, layout/
   CLAUDE.md stubs.
10. .githooks/pre-commit enforcing role paths (ROLE env var: verifier may only
    touch rtl/tb/** and verif/simpoints.yaml entries without limits;
    implementer only rtl/src/**; human/unset = anything). Wire it with
    `git config core.hooksPath .githooks` in scripts/setup.sh.
11. .gitignore: LibreLane runs/, Vivado .Xil/ and project dirs, ngspice *.raw,
    docs/ai/CONTEXT.md, build logs.
12. .github/CODEOWNERS and pull_request_template.md per repo-structure.md.
Commit in logical chunks on a branch `bootstrap`, open a PR, and give me a
summary of anything you had to assume.
```

## 2. Root CLAUDE.md (draft)
```
# ttsky26d-psu agent rules
Spec: docs/plan/plan-revA.md (authority), docs/architecture.md (interfaces).
Read docs/decisions/LOG.md before changing anything architectural.

## Build
- Everything runs through make. Before opening or updating a PR: make quick.
- make full is the PR gate and runs on the build server. "No status yet" is not a failure.
- Vivado/xsim and the SCU35 board exist only on the build server.

## Never
- Merge PRs. Edit tt/, ip/, generated regmap files, docs/contracts/, hil/vectors/,
  or any sim limit. Change an accepted decision.
- Weaken, delete or skip a check to make something pass.
- Use parallel multipliers or wide registers in rtl/src (area: 2x2 tile, lean core).

## Roles (set ROLE before working)
- verifier: writes rtl/tb/** from the contract only. Never read rtl/src/.
- implementer: writes rtl/src/** from the contract only. Never read rtl/tb/ or hil/vectors/.
- Run the other side's work only as a black box via make.

## Gate safety (hard rules)
- Q1..Q4 forced low combinationally by ena=0, rst_n=0, hw_kill_n=0, or a latched fault.
- HS and LS of one leg never high together. Gates low after reset until unlock + enable.
- All async inputs through 2-FF synchronizers.

## Stop and ask a human (open a needs:decision issue) when
- The contract is ambiguous, contradictory or infeasible.
- A change touches pinout, regmap addresses, gate pins, safety/fault logic, tt/ or ip/.
- A sim limit would need to change, or a fix contradicts a decision.
- Analog sizing or layout geometry would change.
- Four distinct approaches on one task have failed.

## Records
- New design choice -> docs/decisions/D-YYYYMMDD-<slug>.md (status proposed unless it's
  inside the task's scope).
- Deviation from the plan -> docs/plan/deviations/DEV-YYYYMMDD-<slug>.md.
- Log the prompt that started the work in docs/ai/prompts/.

## Style
- VHDL-2008 for modules, SystemVerilog for testbenches, Tcl for tool scripts,
  Python for math, models and runners. Keep idioms simple. One clock domain.
```

## 3. First issues, in gate order
| # | Gate | Issue | Owner |
|---|---|---|---|
| 1 | 11-01 | **Dummy macro end to end:** VHDL counter -> `ghdl --synth` Verilog -> LibreLane harden -> place in 2x2 analog template -> LVS -> local precheck -> push to tt repo, TT Action green | Blake (harden) + Calvin (template/LVS) |
| 2 | 11-01 | Python reference model: plant (power-system.md baseline), PI loops, fixed-point widths, first SAR bits/latency numbers | Blake (agents) |
| 3 | 11-01 | Skeleton core synthesis for a first area number | Blake (agents) |
| 4 | 10-29 | SAR source pick + interface TBDs (architecture.md SAR section) | Calvin |
| 5 | 11-05 | SCU35 bring-up via the AMD MCP: blinky, UART loopback, `make hil` programming path | Blake (agents) |
| 6 | 11-05 | Contracts + verifier/implementer runs: gate_safety, spi_slave, regfile, dpwm, protect | Blake (agents; Blake approves contracts) |
| 7 | 11-05 | HIL plant RTL + harness + host scoring | Blake (agents) |
| 8 | 11-08 | Contracts + runs: mode_fsm, cv_cc, sar_if, spi_master; closed-loop CV on HIL | Blake (agents) |
| 9 | 11-11 | CC + crossover on HIL; ADC sweep report | Blake (agents) |
| 10 | 11-12 | SAR schematic corners + first layout DRC/LVS | Calvin |
| 11 | 11-14 | puf, dbg_mux, core_top; RTL freeze | Blake (agents) |
| 12 | 11-18 | Final harden; analog layout freeze | Blake / Calvin |
| 13 | 11-21 | Top-level integration, full LVS; info.md draft | Calvin / Blake |
| 14 | 11-23 | GDS freeze, precheck green; submit 11-25 | both |

## 4. Running the contract split by hand (until December)
```
# one-time per block
git worktree add ../wt-verify-dpwm -b verify/dpwm
git -C ../wt-verify-dpwm sparse-checkout set --no-cone '/*' '!/rtl/src/'
git worktree add ../wt-impl-dpwm -b impl/dpwm
git -C ../wt-impl-dpwm sparse-checkout set --no-cone '/*' '!/rtl/tb/' '!/hil/vectors/'
```
- In each worktree add `.claude/settings.local.json` deny rules for the other side's paths (e.g. `Read(./rtl/src/**)` for the verifier), and set `ROLE` for the hook. Check the rules with `/permissions`.
- Verifier session (Opus) and implementer session (Haiku) each get: "Implement your side of docs/contracts/dpwm.md."
- Merge both branches into an integration branch, run `make quick`. On a failure, open a fresh Opus session as triage with the contract, the failing REQ and both sources, and route the verdict (IMPL / TEST / CONTRACT / ENV) per dev-process.md 1b.

## 5. Daily rhythm (suggested)
- Morning: check gates against the freeze table; approve contracts and decisions waiting on you.
- Kick off agent work for the next blocks in parallel worktrees.
- Evening: `make full` on anything ready; merge greens; note deviations.
- Watch subscription usage; keep Opus for verifier, triage and review in the last week.
