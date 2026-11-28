# 2026-11-17 Draft contracts for the remaining core blocks

Given by: Blake, through the main Claude Code session (relayed to a subagent), session https://claude.ai/code/session_017aufNXGYbNVn44daf9JBvs

## Prompt (as relayed)
Draft interface contracts (not RTL, not testbenches). Read CLAUDE.md, plan-revA, architecture.md,
the decisions log and its decisions, regmap.yaml, power-system.md, hil/model/, and the approved
dpwm/spi_slave contracts plus the gate_safety/regfile/protect drafts as format examples. Do not read
rtl/src or rtl/tb. Never edit docs/contracts/.

Context: the schedule is badly behind; Blake wants the simplest viable scope. Accepted today:
D-20261117-sar-vout-only, D-20261117-vset-clamp. Lean core: no parallel multipliers, a bit-serial
MAC shared by both PI loops.

Task: start from origin/model/python-ref, branch contracts/drafts-1117. Write draft contracts
(md + yaml, REQ-<block>-NN, testable limits, interface tables, "Open questions for the approver",
status draft) in docs/ai/contract-drafts/ for sar_if, spi_master, adc_sel, cv_cc, mode_fsm,
dbg_mux and core_top / tt_um_cdbn_psu (pin map exactly per architecture.md, unused outputs low,
uio_oe, wiring; PUF registers read 0). Write DEV-20261117-drop-puf (proposed). Update the drafts
README; log this prompt; run make quick; commit, push, and open a PR against model/python-ref.
Do not merge.

## Result
- Seven draft contracts (md + yaml) in docs/ai/contract-drafts/, README table updated.
- docs/plan/deviations/DEV-20261117-drop-puf.md (proposed).
- Open questions are listed per contract and in the PR body.
