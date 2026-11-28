# 2026-11-25 Verifier round 3: benches for D-20261125-area-cuts-round3

Given by: Blake's lead session (Claude Code), to the verifier subagent (same session as
2026-11-20-verif-resize-2x2), session https://claude.ai/code/session_017aufNbKkRxhSsC1JCZJ9Se

## Prompt
Round 3 for the verifier (same rules as before: ROLE=verifier, contracts only, never read rtl/src
or hil/vectors, never edit docs/contracts, tt/, ip/, rtl/regmap/gen/ or sim limits, never
weaken/skip/delete a check to make something pass).

Blake accepted D-20261125-area-cuts-round3 on 2026-11-25. Implementer pushed
origin/rtl/resize-2x2 at 75aac7d.
1. Merge origin/rtl/resize-2x2 (75aac7d) into verif/resize-2x2.
2. Read D-20261125-area-cuts-round3, regmap.yaml (+ gen/regmap.md), the rev 11-25 drafts
   core_top.md/.yaml, regfile.md/.yaml, dbg_mux.md (now removed).
3. Update benches to the rev 11-25 contracts:
   - regfile: WDOG_MAX.max_on and OVP/UVP/OCP_LIM.code are 8-bit fields at bits 11:4; bits 3:0
     read 0 (REQ-04); ADC_CFG.ch_en is 1 bit; DBG_MUX (0x30) removed, reads 0 (REQ-10); no
     dbg_mux_sel port; REQ-03 list per the draft.
   - core_top: fixed debug pins replace the debug groups (REQ-01); reset uio_out = 0x02 (REQ-03);
     REQ-12's new removed list; new REQ-core_top-16 (8-bit thresholds, each at +-1 code / clk);
     REQ-11 and REQ-14 still hold with the new threshold meaning.
   - dbg_mux: removed by the accepted decision; remove its bench and its sim point.
   - spi_slave: implementation-only rework, approved contract unchanged. Do not change its
     bench; run it and report failing checks exactly.
4. Run make quick and every rtl.*.contract sim point (xsim), report pass/fail with check counts
   and contract questions. Write this log (leave it untracked if the hook blocks it). Commit the
   bench changes with the usual trailer and push verif/resize-2x2. No PRs, no merges elsewhere.

## Result
- regfile bench: table regenerated from regmap.yaml; DBG_MUX dropped from the RW set, 0x30 added
  to the removed list; UVP_LIM is the "other register" in the unlock tests.
- core_top bench: debug-pin checks (uio[1..7]); RAW_IN latency now checked over SPI timing;
  uio_out = 0x02 in reset; removed CTRL / ADC_CFG / limit / WDOG_MAX bits written on DUT A only;
  REQ-16 limits at +-1 code and the watchdog at M-1, M and a cut at M+1 clk, plus 4095 clk at
  the reset value; an `only16` mode for a new sim point rtl.core_top.thresholds.
- dbg_mux bench deleted; its sim point removal needs a human if the pre-commit hook refuses it.
