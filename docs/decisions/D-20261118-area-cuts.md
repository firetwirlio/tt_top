---
id: D-20261118-area-cuts
title: Area cuts round 1, CV-only silicon (CC in firmware), PUF dropped, STATUS read from block flags, regmap trimmed
status: accepted
date: 2026-11-18
author: agent (Claude Opus 5.5), recommendations accepted by Blake
approver: Blake (2026-11-18)
scope: rtl, regmap, cv_cc, regfile, core_top, plan
supersedes: []
---
## Context
Synthesis estimates of the RTL from PRs #32, #34 and #38 (sky130, before placement) add up to about 32 to 38k um2 of cells:

| Block | Area |
|---|---|
| regfile | about 10 to 15k |
| cv_cc | about 10.6k |
| mode_fsm | about 4.4k |
| dpwm | about 4.3k |
| the other blocks | a few k |

At 45 to 60 % density, the digital region in D-20261109-floorplan-budget holds about 14 to 19k um2. That puts us about 2x over.

## Decision
1. **CV-only silicon.** cv_cc keeps the CV PI loop only. The CC loop, min-select and bumpless CV/CC tracking are removed. Firmware does constant current: it reads Iout (ADC_I / EXT_I, from the external ADC) and lowers VSET. Digital OCP (protect, on ADC_I) and the pin OCP stay in silicon.
2. **PUF dropped.** This accepts DEV-20261117-drop-puf and goes further: the PUF registers are removed, not kept as plain storage.
3. **STATUS fault bits come straight from the owning blocks' latched flags** (gate_safety, protect). The regfile stores no copy, and a write-1-to-clear pulses `clear_strobes` to the owner. One write always clears, and it saves the copy FFs.
4. **A latched fault clears CTRL.enable.** Re-enabling needs the unlock key again.
5. **Register map changes** (rtl/regmap/regmap.yaml):
   - Removed: ISET (0x11), KP_I (0x14), KI_I (0x15), SAR_I (0x20), PUF_CTRL (0x28), PUF_CNT_A (0x29), PUF_CNT_B (0x2A), PUF_RESP (0x2B), CTRL.puf_en, STATUS.cc_active.
   - The other addresses are unchanged. Removed addresses read 0 and ignore writes (REQ-regfile-10).

## Alternatives
- **Rotating the SAR along the bottom edge** (option D in docs/reviews/2026-11-17/sar-layout-options.md). It gains about 10k um2 but redoes the analog layout.
- **A more serial cv_cc datapath.** Kept as round 2 if the harden still doesn't fit.
- **Dropping shadow registers, or turning GAIN_BOOST, MODE_HYST and DBG_MUX into constants.** Round 2, decided against the real harden numbers.

## Justification
- Dropping CC removes one integrator, an error path, the min-select and three registers. CC already depended on the external ADC (D-20261117-sar-vout-only), so silicon CC added area without adding a sensor.
- The PUF was the plan's first cut.
- Reading STATUS from the block flags fixes a real bug (one W1C couldn't clear) and saves flip-flops.

## Keep in mind
- **CC responsiveness:** firmware CC is slower than the silicon loop, so the bench-PSU CC is a firmware feature for rev A. Hardware OCP (pin and digital) still protects the stage.
- **plan-revA:** the scope says "CV/CC". Record the change as a plan deviation when the plan is next revised.
- **Contracts to update:** cv_cc, regfile, core_top, dbg_mux (if any group shows cc_active) and the model's controller.

## Links
- PRs #32, #34, #38; D-20261109-floorplan-budget; DEV-20261117-drop-puf; issue #5

## Superseded by
