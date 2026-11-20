---
id: D-20261120-area-cuts-round2
title: Area cuts round 2, fit the digital core in x 190..332 beside the final SAR block
status: proposed
date: 2026-11-20
author: agent (Claude Opus 5.5), requested by Blake
approver:
scope: rtl, regmap, cv_cc, mode_fsm, regfile, adc_sel, dpwm, dbg_mux, core_top, fw, plan
supersedes: []
---
## Context
Calvin's SAR block is final for the floorplan (origin/calvin/sar-front-end 90b1f05, 2026-11-19):
`sar_adc_wrap` LEF is 190.000 x 225.760 um, full tile height, SAR pins on the x = 190 edge. That
is the left column of D-20261109-floorplan-budget, so the digital core keeps x 190..332, about
142 x 220 um = 31k um2. At 55 to 60 % placement density that holds about **17 to 19k um2** of cells.

Measured 2026-11-20, after round 1 (D-20261118-area-cuts) and with core_top updated to the rev
11-18 contract (branch rtl/resize-2x2). GHDL 7.0-dev synth + Yosys 0.70 (iic-osic-tools 2026.10) + sky130_fd_sc_hd tt_025C_1v80,
pre-placement, no buffering or fill:

| Block | Area um2 | FF area um2 (~count) | Logic um2 |
|---|---|---|---|
| regfile | 12,234 | 6,970 (~280) | 5,264 |
| cv_cc | 6,739 | 2,876 (~115) | 3,863 |
| mode_fsm | 4,442 | 751 (~30) | 3,691 |
| dpwm | 4,362 | 1,680 (~67) | 2,682 |
| spi_slave | 2,935 | 1,903 (~76) | 1,032 |
| spi_master | 2,390 | 1,583 (~63) | 807 |
| gate_safety | 1,592 | 781 | 811 |
| sar_if | 1,431 | 1,056 | 375 |
| adc_sel | 1,150 | 726 | 424 |
| protect | 865 | 150 | 715 |
| dbg_mux | 445 | 175 | 270 |
| **core_top (flattened)** | **38,018** | **17,550 (697 FFs)** | 20,468 |

The core is about **2x over** budget. The flip-flops alone (17.5k) fill the budget. Code-only
changes that keep every contract (serial mode_fsm, a leaner regfile read mux) are worth about
3 to 5k um2. That is not enough, so functions have to leave silicon.

## Options (estimates; FF ~25 um2 + ~15-20 um2 of read mux per register bit)

| | Package | Removes | Est. core | Fits 17-19k? |
|---|---|---|---|---|
| 1 | Code only (no contract change) | serial mode_fsm compare chain, regfile mux trim | 33 to 35k | No |
| 2 | Lean silicon CV | 1 + KP_V, KI_V, GAIN_BOOST, INT_LIMIT, SS_RATE, MODE_HYST as generics; SCRATCH; PWM dither; adc_sel (V = SAR, I = ext fixed); dbg_mux 3 groups | about 27 to 29k | No. Not even with the rotated SAR (option D, +10k region, about 24k cells) |
| **3** | **Firmware loop (recommended)** | 2's register cuts + cv_cc + mode_fsm + VSET + CTRL.loop_en/mode_force + DUTY_ACT. Firmware reads SAR_V / EXT_V / EXT_I over SPI and writes DUTY_BUCK / DUTY_BOOST (shadowed, applied at period_end) | about 18 to 20k | Yes at about 60 %; confirm at harden |

## Decision (proposed)
Package 3. Silicon becomes the safe power-stage front end: SPI register file, DPWM (two duty
registers, deadtime, sample point), gate_safety unchanged, protect (OVP/UVP/digital OCP) and
the pin OCP unchanged, sar_if and spi_master capture. CV and CC both run in firmware, like CC
already does after round 1.

Gate-safety rules, the unlock sequence, the fault latching and the pin map do not change.

## Downsides
- The silicon CV loop is the plan's centrepiece (plan-revA scope "CV/CC"). Loop rate is set by
  the MCU and the SPI: spi_slave samples SCLK with 2-FF syncs at 50 MHz, so SCLK about 8 MHz
  max. A read pair plus a duty write takes about 8 us, so 10 to 50 kHz loop rates are possible
  but firmware-bound. Needs a plan deviation (DEV-) and a firmware loop task.
- Throws away the verified cv_cc and mode_fsm RTL and benches (keep them in git for rev B).
- Contracts to change: regfile, core_top, dpwm (dither), dbg_mux, adc_sel (removed), cv_cc and
  mode_fsm (removed), the HIL closed-loop sim points (REQ-core_top-09 moves to a firmware-in-loop
  HIL test).

## Alternatives
- Package 2 + rotate the SAR (option D in docs/reviews/2026-11-17/sar-layout-options.md):
  keeps a silicon loop with fixed gains, still about 4k over on estimates, and redoes Calvin's
  layout a week before submit. Not recommended.
- Package 1, then harden and see: cheap, but the gap is too large for density alone to close.

## Keep in mind
- Every number above is pre-placement. Issue #5's first real harden number decides the final fit.
  Re-run the measure after the cuts.

## Links
- D-20261109-floorplan-budget, D-20261118-area-cuts, D-20261118-sar-macro-source (Calvin)
- docs/reviews/2026-11-17/sar-layout-options.md, issue #5
