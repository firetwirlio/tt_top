# 2026-11-20 Verifier benches for the resized 2x2 core (firmware loop)

Given by: Blake's lead session (Claude Code), to a verifier subagent, session
https://claude.ai/code/session_017aufNbKkRxhSsC1JCZJ9Se

## Prompt
ROLE=verifier for the ttsky26d-psu repo. Read CLAUDE.md first and obey it exactly. As verifier
you write rtl/tb/** (SystemVerilog) and verif/simpoints.yaml entries from the CONTRACTS ONLY. You
must NEVER read rtl/src/**, never read hil/vectors/, never edit docs/contracts/, tt/, ip/,
rtl/regmap/gen/, or any sim limit. Never weaken, skip or delete a check to make something pass.
Run the RTL only as a black box through make.

Context: Blake accepted D-20261120-area-cuts-round2 today (firmware loop). The implementer pushed
origin/rtl/resize-2x2 (0416ca7). Read the decision, DEV-20261120-firmware-loop, regmap.yaml
(+ gen/regmap.md read-only) and the revised drafts regfile.md/.yaml and core_top.md/.yaml.
cv_cc, mode_fsm and adc_sel are removed from silicon. Existing benches are on
origin/verif/safety-regfile-protect, origin/verif/sar-spim-adcsel-dbg, origin/verif/cvcc-modefsm
and origin/verif/dpwm-spi.

Task:
1. Branch verif/resize-2x2 from origin/rtl/resize-2x2; bring in the rtl/tb benches and simpoint
   entries needed (rtl/tb/** and verif/simpoints.yaml only, no rtl/src).
2. Update the regfile bench to the revised contract (REQ-regfile-01..10, 12; REQ-03 every RW
   field; REQ-05 read back at once, output follows on the clk after the write; REQ-11 removed;
   period_end and status_live gone; removed registers read 0 per REQ-10).
3. Write or update a core_top bench: REQ-core_top-01..06, 08, 11 (OCP on EXT_I and OVP on EXT_V
   via an ext-ADC SPI model in the tb), 12, 13, 14. REQ-15 (HIL firmware loop, no limits): a
   draft/disabled simpoint only if the format supports it; otherwise list it. No invented limits.
4. No benches or simpoints for the removed blocks (cv_cc, mode_fsm, adc_sel).
5. Run make quick and the touched sim points; report check counts faithfully.
6. Log this prompt here; commit; push verif/resize-2x2. No PR, no merge, no push to main.
Contract ambiguities go in the report as questions.

## Result
- Benches brought in: gate_safety, protect, regfile (safety branch); sar_if, spi_master, dbg_mux
  (sar branch). adc_sel, cv_cc, mode_fsm benches left out per D-20261120-area-cuts-round2.
- regfile bench and its table generator updated to the 11-20 port list and requirements.
- New rtl/tb/core_top bench (two DUT copies for the REQ-12 pin compare, ext ADC and SAR models).
- New simpoint entries (limits {}) for gate_safety, regfile, protect, sar_if, spi_master, dbg_mux
  and core_top. REQ-core_top-15 has no entry: the manifest has no draft/disabled form.
- This file is outside the verifier's commit paths (.githooks/pre-commit), so it was left for a
  human to commit.
