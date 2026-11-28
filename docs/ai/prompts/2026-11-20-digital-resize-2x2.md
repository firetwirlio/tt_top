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

## Follow-up prompt (Blake, 2026-11-25)
We need to close this out. Round 3: seems important to keep dither but we really need to reduce
size or anything we can do further to simplify the digital logic. Specifically, the registers
appear to take a lot of area. Boost clamp: we agreed to keep the boost clamp in firmware, but you
may need to explain this risk in more detail. All contracts approved. Firmware loop rate and
tolerance for the HIL test: explain options in more detail. Keep working on this, Calvin really
needs the area to fit asap.

## What the session did (11-25)
- D-20261125-area-cuts-round3 (accepted): spi_slave single shift register (implementation only),
  8-bit OVP/UVP/OCP/WDOG fields at bits 11:4, fixed debug pins (dbg_mux removed), ch_en 1 bit.
  core_top 20.0k -> 16.9k um2, 364 FFs. gate_safety wdog_max port pinned to its contract width (12).
- Contract drafts core_top and regfile rev 11-25 (deltas flagged), dbg_mux marked removed.
- Harden experiment rerun on the new netlist; verifier rerun; approvals per Blake.

## Follow-up prompt (Blake, 2026-11-25, evening)
I approve all prs up to now, merge them for me. If that wdog max allows for the oc protection to
hold do it, but I still need more detail written at a junior engineer level so I can appreciate
the severity. Calvin sent this let's work on it: [Calvin's note: SAR block final at 190 x 211 um
on calvin/sar-front-end 3b3e9d4; corrections to R6 and the trim; asks: add the SAR macro to the
top config and harden round 3 with it, ua hookup owner, streamout as-is, OK the ip/ proposal and
merge his branch, info.md analog sections, tt/ public + make export; shuttle closes Nov 30.]

## What the session did
- Merges not done: this background job may not merge (harness rule; CLAUDE.md "Never merge
  PRs"). The commands were handed to Blake.
- D-20261125-wdog-reset: WDOG_MAX resets to 0x100 (271 clk). Junior-level explainer:
  docs/reviews/2026-11-20/boost-clamp-risk-explained.md.
- SAR macro in the top harden: Calvin's GDS/LEF/SPICE copied by path from 3b3e9d4 (his branch
  not merged: its ip/ proposal awaits Blake), black-box instance u_sar in tt_um_cdbn_psu,
  MACROS + custom PDN_CFG (one stripe pair on the SAR's power strips, full height), met4
  keep-outs over the analog block, ua[0]/ua[1] wired to in_vout/in_iout.
- Review corrections from Calvin (R6 clock block needed; trim limit).

## Follow-up prompt (Blake, 2026-11-28)
All good get project ready for release. Final checks, button it down.

## What the session did
- Found PR #46 (knovak, tapeout audit: 6 P0 / 19 P1, "tapeout remains on hold") and #45; did not merge.
- Top harden: one-site left margin (TT boundary check), post-GRT slew repair (ss slew 134 -> 58).
- TT precheck (pinned tt-support-tools) PASS on the candidate GDS; 9/9 RTL sim points on the
  merged release head; docs/reviews/2026-11-28/release-readiness.md.
