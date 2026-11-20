# 2026-11-20 Resize the digital core to fit beside Calvin's SAR in the 2x2

Given by: Blake (interactive Claude Code session), session
https://claude.ai/code/session_017aufNbKkRxhSsC1JCZJ9Se

## Prompt
we need to resize the digital logic to fit inside calvins 2x2. lets pull that based off his
current commits then resize to accomidate. explain every step once youre dojne cuz i dont know
whats the handoff here, but its probably cuz it needs to be smaller hence we need to go simpler.

(Follow-up mid-task: "explain what youre doing to the puf".)

## What the session did
- ROLE=implementer (rtl/src and contracts only; rtl/tb not read).
- Read Calvin's branch origin/calvin/sar-front-end (90b1f05, 2026-11-19): sar_adc_wrap is
  190 x 225.76 um, so the digital region stays x 190..332 (D-20261109-floorplan-budget).
- Branch rtl/resize-2x2 = origin/rtl/core-top + rtl/cvcc-modefsm + rtl/safety-regfile-protect
  + rtl/sar-spim-adcsel-dbg. Updated core_top to the rev 11-18 core_top contract draft.
- Measured area with GHDL + Yosys + sky130_fd_sc_hd tt (pre-placement). Wrote
  D-20261120-area-cuts-round2 (proposed) with the numbers and cut packages.

## Follow-up prompt (Blake, 2026-11-20)
go with the firmware loop, then simplify and get a throughough PDR/CDR document ready for my
review. allow other halted chates to finisht ehir work.

## What the session did next
- D-20261120-area-cuts-round2 accepted (firmware loop); DEV-20261120-firmware-loop.
- regmap.yaml cut and regenerated; regfile, core_top rewritten; cv_cc, mode_fsm, adc_sel RTL
  removed; regfile applied shadow copies dropped (dpwm already captures at period start).
- Contract drafts core_top and regfile revised; cv_cc, mode_fsm, adc_sel drafts marked removed.
- core_top 38.0k -> 20.0k um2 pre-placement; harden experiment in a 142 x 220 um die.
- PDR/CDR review doc written as a Claude Doc for Blake.
- Peer session area-19-25k-branches told about the branch; it was read-only, no collision.
