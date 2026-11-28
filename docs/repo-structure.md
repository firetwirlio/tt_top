# Repo Structure + Build Flow, rev A

Rev A, 2026-10-28. Companion to plan.md, dev-process.md and bootstrap.md (Claude Code kickoff).

## Decisions so far
- **Phasing:** the minimum process is built now; `orchestrator/`, the dashboard/status branch and automated release come in December (see dev-process.md Phasing).
- **HDL:** core written in VHDL, converted to a Verilog netlist (`ghdl --synth`) for LibreLane; verified by the 11-01 dummy-macro gate.
- Main repo: **private**. TT submission repo (`tt/` submodule): **public** (required for the TT app + its GitHub Actions).
- **GitHub is the source of truth only.** Code, plans, decision log, prompt logs, review docs, PRs, dashboard. **No AI keys or tokens in GitHub** (no repo secrets, no AI workflows).
- **All AI runs locally in Claude Code.** Blake's agents run on Blake's PC on his subscription; Calvin's agents run on his machine on his own subscription. They talk to GitHub through each person's local `git`/`gh` login.
- **Blake's PC is the build server.** It runs `make full` for PRs and reports the result back as a PR status check. Only the `tt/` repo uses GitHub-hosted runners (TT's own gds/precheck/docs workflows, free because it's public).
- **No CI on plain pushes.** Agents build as often as they like during development (`make quick` or any target). The formal `make full` runs once per PR, after AI review, as the validation gate. If it breaks, the agent fixes it before the PR reaches a human.
- FPGA and HIL (hardware-in-the-loop) stay in separate top-level dirs. HIL runs on an AMD Spartan UltraScale+ SCU35 kit on USB to the build server.
- Analog/layout tooling: Magic as the default layout setup; KLayout kept as an optional slot pending Calvin.
- Everything buildable from `make` with no GUI.

## Directory tree
```
ttsky26d-psu/                    private main repo (main branch)
├── README.md                    one paragraph + link to the dashboard (status branch) + "start here" links
├── CLAUDE.md                    repo-wide rules for AI agents
├── Makefile                     single entry point; build server only calls make targets
├── tt/                          SUBMODULE -> public tt_um_<name> (ttsky-analog-template)
│   ├── info.yaml  src/project.v  docs/info.md  gds/  lef/  test/
├── rtl/                         Blake (VHDL modules, SV testbenches; VHDL -> Verilog netlist for hardening)
│   ├── CLAUDE.md                HDL style rules, naming, reset/clock conventions, kill/reset rules
│   ├── src/                     spi_slave, regfile, dpwm, mode_fsm, pid, protect, puf, adc_sel, core_top
│   ├── tb/                      SystemVerilog testbenches (one per block + core_top); written by the verifier role only
│   ├── regmap/                  regmap.yaml -> generated VHDL pkg, C header, Python dict, docs table
│   └── sim/                     run scripts (Tcl for xsim, GHDL/nvc lint)
├── fpga/                        Vivado non-project flow for the SCU35 (SU35P): build.tcl, program.tcl, xdc/, hil_top,
│                                sar_model, ext_adc_model, uart host bridge, small ILA
├── hil/                         pre-tapeout: plant model RTL + reference model + golden vectors + host scoring scripts
│   ├── model/                   reference model (Python proposed; pending)
│   ├── plant_rtl/               fixed-point plant (VHDL is fine here: FPGA only, never taped out)
│   ├── scenarios/               HIL scenario definitions (start-up, Vin sweep, load step, CV/CC, short, ADC sweep)
│   ├── host/                    Python: drive scenarios over UART, log, score vs contract limits -> results.json
│   └── vectors/                 golden vectors shared with rtl/tb; human-owned, agents can't edit
├── fw/                          post-tapeout: board MCU firmware, SCPI, plotting
├── analog/                      Calvin: xschem + ngspice (view-first, JKU style)
│   ├── CLAUDE.md
│   ├── xschem/                  sar/, comparator/, mux/, top/
│   ├── sim/                     testbenches; each has a .meas file with pass/fail limits
│   └── xschemrc
├── layout/
│   ├── CLAUDE.md
│   ├── .magicrc                 sources $PDK_ROOT/sky130A/libs.tech/magic/sky130A.magicrc
│   ├── mag/  maglef/            Magic sources
│   ├── digital/                 LibreLane config to harden core_top as a macro
│   ├── scripts/                 batch Tcl: drc.tcl, extract.tcl, gds_write.tcl, lef_write.tcl
│   ├── klayout/                 optional DRC deck / scripts (pending Calvin)
│   └── reports/                 committed DRC/LVS/PEX summaries only
├── verif/
│   ├── simpoints.yaml           manifest of EVERY sim point: tool, command, limits, runtime, inputs, quick/full flag; human-owned
│   └── runner/                  Python: runs quick or full set, parses results, writes results.json + summary.md
├── orchestrator/                local agent loop (runs on each person's PC, never in GitHub)
│   ├── run.py                   polls repo + GitHub via gh, dispatches roles, enforces escalation ladder
│   ├── prompts/                 planner.md, worker.md, checker.md, reviewer.md, adversary.md, escalate.md
│   ├── config.yaml              models per role, attempt limits, max turns, parallel worktrees
│   └── dashboard/               gen_dashboard.py (+ templates) -> status branch
├── ip/                          third-party SAR submodule(s), pinned
├── hw/                          post-tapeout: power board (KiCad)
├── docs/
│   ├── architecture.md  power-system.md  repo-structure.md  dev-process.md  (copied from the project docs at bootstrap)
│   ├── contracts/               <block>.md + <block>.yaml: interface + REQ-<block>-NN requirements; human-approved
│   ├── plan/                    plan-revA.md (frozen), living-plan.md, deviations/DEV-*.md (one file each)
│   ├── decisions/               D-YYYYMMDD-<slug>.md (one file each); LOG.md generated from them, never hand-edited
│   ├── escalations/             E-NNNN-<slug>.md: problems handed to a human after the agent ladder
│   ├── ai/
│   │   ├── CONTEXT.md           generated locally at agent start (gitignored): plan rev, active decisions, open escalations
│   │   ├── prompts/             YYYY-MM-DD-<slug>.md   human prompts as given + context links
│   │   ├── tasks/               T-NNNN-<slug>.md       one per task, with attempt log (see dev-process.md)
│   │   ├── reviews/             PR-<n>-review.md, PR-<n>-adversarial.md
│   │   ├── runs/                PR-<n>.md              roles run, models, attempts, outcome
│   │   └── templates/           task, decision, escalation, review, plan-rev
│   └── bringup/  meas/          silicon results (summer 2027)
├── scripts/                     export_to_tt.sh, regmap_gen.py, check_env.sh
├── env/                         Dockerfile FROM pinned iic-osic-tools tag; tool versions file
└── .github/
    ├── CODEOWNERS               rtl/fpga/hil/fw/orchestrator -> Blake; analog/layout -> Calvin; docs/decisions -> both;
    │                            docs/contracts, hil/vectors, sim limits -> human-owned; rtl/tb vs rtl/src split by role hooks
    └── pull_request_template.md links: plan section, tasks, decisions touched, sim points added

status branch (generated, never merged into main)
├── DASHBOARD.md                 home page: traffic lights, needs-attention, progress
├── builds/                      B-NNNN-<sha7>.md one summary per build
└── data/                        status.json (machine-readable copy of the dashboard)
```

## Magic setup (pick)
- One pinned Docker image (iic-osic-tools, fixed tag in `env/`) on every machine. It already ships Magic, KLayout, netgen, ngspice, xschem, GHDL/nvc, LibreLane/OpenROAD.
- `layout/.magicrc` sources the PDK magicrc, then adds the project paths (`mag/`, `ip/` cells). Use TT's `magic_init_project.tcl` once to start from the 2x2 analog template DEF.
- All Magic actions also exist as batch scripts: `magic -dnull -noconsole -rcfile layout/.magicrc layout/scripts/drc.tcl`. GUI is for drawing only; DRC, extraction, LVS, GDS/LEF export are scripts so the build server and agents can run them.
- LEF export uses `lef write ... -pinonly` (TT requirement). GDS/LEF names must match `top_module`.

## Make targets
| Target | What it runs | Tool |
|---|---|---|
| `make lint` | VHDL analyze (GHDL/nvc), SV parse, Tcl/Python lint | container |
| `make regmap` | regenerate VHDL pkg / C header / docs from regmap.yaml; fail if git diff | Python |
| `make sim-rtl` | all block + core SV testbenches | Vivado xsim (Blake's PC only) |
| `make sim-hil` | closed-loop RTL controller + plant vs golden vectors (short runs) | xsim |
| `make hil` | FPGA HIL: build bitstream, program the SCU35 over USB (Vivado batch / hw_server), run scenarios, score vs contract limits | Vivado + SCU35 (build server) |
| `make sim-analog` | ngspice testbenches, nominal corner | container |
| `make sim-corners` | ngspice PVT (process/voltage/temperature) corners, Monte Carlo | container |
| `make harden` | LibreLane on core_top | container |
| `make gl-sim` | gate-level sim of hardened netlist with sky130 cell models | Icarus/Verilator in container (portable to Calvin; xsim support for sky130 models unproven) |
| `make sta` | static timing sign-off at the TT clock across corners (LibreLane reports) | container |
| `make drc lvs pex` | Magic DRC, netgen LVS, Magic PEX (parasitic extraction) | container |
| `make sim-post` | post-layout ngspice sims on extracted netlists | container |
| `make fpga` | Vivado bitstream for the SCU35 only (no programming) | Vivado |
| `make export` | stage GDS, LEF, black-box Verilog, metadata, documentation and checksums in `build/export/` | shell |
| `make precheck` | TT precheck locally on `tt/` | container |
| `make quick` | fast subset (lint, regmap, block TBs, analog nominal) for dev loops and agents | runner |
| `make full` | every sim point in the manifest (the PR gate); runtime to be measured week 1 | runner |
| `make dashboard` | regenerate DASHBOARD.md + status.json from repo state and latest results | Python |
| `make context` | regenerate docs/ai/CONTEXT.md locally | Python |
| `make decisions-log` | regenerate docs/decisions/LOG.md from the D-files | Python |

## Build triggers
| Trigger | What runs | Where |
|---|---|---|
| push to any branch | nothing | n/a |
| agent development loop | `make quick` or any target, as often as needed | the developer's own PC |
| PR passes AI review + adversarial review | `make full` (all sim points incl. corners, Monte Carlo, harden, gate-level, DRC/LVS/PEX, post-layout, TT precheck, export dry-run) | Blake's PC |
| `make full` fails on a PR | back to the agent ladder to fix, then `make full` again | Blake's PC |
| manual | `make full` or any target; FPGA build + on-board HIL when the board is attached | Blake's PC |
| PR on tt repo | TT's built-in gds / precheck / docs workflows | GitHub-hosted (public, free) |

- Rule: nothing reaches `tt/` unless `make full` passed on the **main** commit being exported. A PR-head pass doesn't cover the merge commit, so the export step re-runs `make full` on main first (avoids forcing every open PR to re-run after each merge).
- One full build at a time. A new commit on a PR cancels that PR's running build.
- Each sim point in `simpoints.yaml` has: id, owner, command, pass limits, expected runtime, input globs (for staleness), last-known-good. Results feed the dashboard.

## Build server (Blake's PC)
- The orchestrator runs `make full` and posts the result to the PR as a commit status (`build/full`) with `gh` using Blake's local login. No GitHub Actions runner and no repo secrets needed.
- Note: anyone with write access can post a commit status, so `build/full` green is trusted, not enforced. Fine for two people; stated so nobody assumes otherwise.
- EDA steps run inside the pinned container; Vivado runs on the host. Same `make` targets everywhere.
- **SCU35 on USB** (JTAG + UART). Agents program and debug it interactively through the AMD agent plugin + MCP server; `make hil` does the same through Vivado batch Tcl so scored runs don't depend on the agent. Pin the Vivado, plugin and MCP server versions in `env/`.
- Only one thing drives the board at a time: `make hil` takes a lock file; interactive agent debug waits for it.
- Runs as a dedicated non-admin user with its own work dir.
- If the PC is off, PRs just wait. CLAUDE.md tells agents that "no status yet" is not a failure.
- Full logs stay on the PC (`~/ttbuilds/B-NNNN/`, keep last N). Each build's summary, with the tail of any failing step, goes to the status branch so Calvin and reviewers can see it.

## Release to TT
1. PR merged to main after passing `make full`.
2. Orchestrator re-runs `make full` on main, then `make export`. Review the staged `build/export/info.yaml` and the datasheet from the public checkout. Human-curated public metadata must already match the candidate fields. `EXPORT_TO_TT=1 make export` checks the passed run’s input and output SHA-256 receipts and re-evaluates its physical metrics. It then installs the generated views and verifies every staged digest against the public files. From the public checkout, `shasum -a 256 -c ../build/export/SHA256SUMS` repeats that comparison. The orchestrator pushes a branch to the public tt repo, opens a PR there (Blake's local git login, no stored token). This export step is the only thing allowed to write `tt/`.
3. TT's own gds/precheck workflow runs on that PR (free, public repo).
4. Human merges the tt PR (this is the human tapeout gate).
5. Orchestrator bumps the `tt/` submodule pointer in main via PR.

## GitHub plan note
- Protected branches, required status checks, required reviewers and code owners on **private** repos need GitHub Pro or Team (Free only has them on public repos).
- Confirm the $10/mo is GitHub Pro and not Copilot Pro. GitHub Pro is ~$4/mo; Copilot Pro is $10/mo and doesn't unlock these.
- Branch protection on `main`: require the `build/full` status, no direct pushes. **No required approval** (decided 2026-10-26: the PR gate is a formality, self-approval is fine). CODEOWNERS stays for review requests only. Leave `status` unprotected.
- Machine accounts for agent PRs are optional now that approval isn't required; useful later only to tell agent PRs from human ones at a glance.
- Peer reviewers need read access to the private repo to see the dashboard.

## PR lifecycle (short version; full detail in dev-process.md)
```
plan rev -> planner (Opus) writes tasks -> workers (Haiku) implement, checker (Opus) verifies each task
  -> draft PR -> review (Opus) + adversarial review (fresh Opus session) -> fixes
  -> make full on Blake's PC -> fail? back to workers/ladder
  -> green -> PR ready, ping human -> human approves + merges (agents never merge)
```

## Where AI fits well vs not
- Strong: RTL + testbenches, regmap generation, HIL vectors, firmware, build scripts, sim harnesses, result parsing, DRC/LVS log triage, docs.
- Weak: drawing analog layout, analog sizing judgment. Treat as human-owned with AI support.

## Open questions
- If `make full` runs for hours per PR, switch to: affected-area targets per PR + full nightly + mandatory full before export? Decide after measuring in week 1.
- Is the $10/mo GitHub plan GitHub Pro or Copilot Pro?
- Calvin: Magic-only DRC/LVS, or also KLayout DRC in the full build?
- Reviews on Calvin's PRs: run by his agents, or by Blake's agents as an independent cross-check (and vice versa)?

The public datasheet’s gate-disabled register and pin sequence can be replayed from the private source root with `verif/submission/bringup.sh` (GHDL, VHDL-2008). It uses digital stand-ins for the connected voltage SAR and external SPI ADC. The full verification set runs this check.
