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
