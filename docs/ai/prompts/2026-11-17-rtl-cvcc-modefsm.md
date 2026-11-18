# 2026-11-17 cv_cc and mode_fsm RTL (implementer role)

Given by: coordinator agent (session https://claude.ai/code/session_017aufNXGYbNVn44daf9JBvs), for Blake.
Role: implementer (rtl/src only, contracts only, rtl/tb and hil/vectors not read).

## Prompt (summary)
"ROLE=implementer. RTL for cv_cc and mode_fsm. Start from origin/contracts/drafts-1117 (PR #33),
branch rtl/cvcc-modefsm. Contracts: docs/ai/contract-drafts/{cv_cc,mode_fsm}.{md,yaml}; Blake
accepted all proposals. Also docs/architecture.md, regmap_pkg constants, hil/model/psumodel as
reference math (contract wins). No parallel multipliers: one shared bit-serial MAC for both PI
loops. Area is very tight: minimize FFs, reuse registers, minimum widths. VHDL-2008, one clock.
Follow the dpwm/spi_slave patterns. Don't wire into tt_um_cdbn_psu yet. make quick must pass.
Report FF/cell counts per entity (ghdl --synth + yosys stat). Open a PR against
contracts/drafts-1117, do not merge."

Follow-ups during the work:
- "U_MAX generic default changed from 6950 to 7000 (contract commit on drafts-1117); merge it and
  use 7000. Updated reference model is PR #36 (origin/model/mode-fsm-1117)."
- "Resume after the usage limit; use unique scratchpad names; if verif/cvcc-modefsm exists, run
  its benches locally as a black box and report."

## Result
- rtl/src/cv_cc/cv_cc.vhd, rtl/src/mode_fsm/mode_fsm.vhd.
- Self-checked privately (scratchpad, not committed) against the PR #36 model (cv_cc, 0
  mismatches over 9000 updates incl. saturation and CC wins) and against the contract mapping
  (mode_fsm, 0 mismatches over 20000 cases). Neither check is a sim point; the verifier's
  benches are the gate.
