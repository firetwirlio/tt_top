# 2026-11-18 RTL update for D-20261118-area-cuts (PR #32)

Given by: Blake's lead session (Claude Code), to an implementer subagent, session
https://claude.ai/code/session_017aufNXGYbNVn44daf9JBvs

## Prompt
ROLE=implementer. Read CLAUDE.md and obey it: write rtl/src/** from the contracts only, never
read rtl/tb/ or hil/vectors/. Never edit docs/contracts/, tt/, ip/, generated regmap files,
sim limits. Gate-safety hard rules apply.

Update the RTL on PR #32 (branch rtl/safety-regfile-protect) for contract changes accepted
2026-11-18 (D-20261118-area-cuts). Merge origin/contracts/drafts-1117 (c917b6b or later).
- regfile: rename status_set to status_flags; the STATUS W1C bits read status_flags directly,
  with no stored copy (REQ-08). New REQ-12: any W1C status_flags bit = 1 clears enabled on the
  next clk, and re-enabling needs the unlock key; a CTRL write with enable=1 while already
  enabled keeps it enabled. The removed registers (ISET, KP_I, KI_I, SAR_I, PUF_*,
  CTRL.puf_en, STATUS.cc_active) disappear from the RTL. Keep the pinned <reg>_<field> port
  naming. Minimize FFs.
- gate_safety: fault_n = 0 while rst_n = 0 (combinational); wdog_max = 0 trips after 1 clk.
- protect: approved and unchanged.
Run make quick, then ghdl --synth + yosys stat (sky130 abc) for FF and area per entity.
Commit, push, update the PR #32 body. Then run the updated verifier benches as a black box
(scratch merge of origin/verif/safety-regfile-protect, run.py --set full --only ...).

## Result
- regfile: status_flags port, no STATUS copy, fault clears enable, removed registers gone.
- gate_safety: fault_n = rst_n and not fault_latched; watchdog already trips at wdog_max = 0
  after 1 clk (comment only).
- Area numbers and bench results in the PR #32 body.
