# 2026-11-25 Verifier round 4: WDOG_MAX reset value 271 clk (D-20261125-wdog-reset)

Given by: Blake's lead session (Claude Code), to the verifier subagent (same session as
2026-11-25-verif-round3), session https://claude.ai/code/session_017aufNbKkRxhSsC1JCZJ9Se

## Prompt
Round 4 for the verifier, same rules as before (ROLE=verifier, contracts only, never read rtl/src
or hil/vectors, never edit docs/contracts, tt/, ip/, rtl/regmap/gen/ or sim limits, never
weaken/skip/delete a check to make something pass).

Blake accepted D-20261125-wdog-reset: WDOG_MAX now resets to 0x0100 (max_on bits 11:4 = 0x10), a
271-clk watchdog limit, instead of 0x0FF0 / 4095 clk. Implementer pushed origin/rtl/resize-2x2 at
ce3517d (also puts the SAR macro into tt_um_cdbn_psu as a black box; the core_top bench
instantiates core_top, so that part should not matter).
1. git fetch origin; reset local verif/resize-2x2 to origin/verif/resize-2x2 (4818f45: dbg_mux
   sim point retired, gate_safety/protect/sar_if/spi_master approved into docs/contracts), then
   merge origin/rtl/resize-2x2 (ce3517d) into it.
2. Read D-20261125-wdog-reset, regmap.yaml, core_top.md (REQ-16: WDOG_MAX resets to 0x100).
3. Update the benches: regfile reset values (REQ-01) from regmap.yaml; core_top REQ-16 reset
   check: at the reset value a gate high for 271 clk does not trip and 272 trips. Keep every
   other check.
4. Run make quick, all rtl.*.contract sim points and rtl.core_top.thresholds; report counts.
   Commit with the usual trailer, push verif/resize-2x2. Leave this log untracked if the hook
   blocks it. No PRs, no merges into other branches.

## Result
- regfile: table regenerated (WDOG_MAX reset 0x0100).
- core_top: REQ-16 reset-value read expects WDOG_MAX = 0x0100. The 4095/4096 test is replaced by
  a test after a chip reset with WDOG_MAX not written (PWM_PERIOD 300): Q1 high 270 and 271 clk
  does not trip, an exact 272 clk pulse trips, and a longer pulse is cut after 272 clk.
