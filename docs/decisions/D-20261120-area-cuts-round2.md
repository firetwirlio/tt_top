---
id: D-20261120-area-cuts-round2
title: Area cuts round 2, firmware loop, to fit the digital core in x 190..332 beside the final SAR block
status: accepted
date: 2026-11-20
author: agent (Claude Opus 5.5), requested by Blake
approver: Blake (2026-11-20, "go with the firmware loop, then simplify")
scope: rtl, regmap, cv_cc, mode_fsm, regfile, adc_sel, core_top, layout/digital, fw, hil, plan
supersedes: []
---
## Context
Calvin's SAR block is final for the floorplan (origin/calvin/sar-front-end 90b1f05, 2026-11-19):
`sar_adc_wrap` LEF is 190.000 x 225.760 um, full tile height, SAR pins on the x = 190 edge. That
is the left column of D-20261109-floorplan-budget, so the digital core keeps x 190..332, about
142 x 220 um = 31k um2. At 55 to 60 % placement density that holds about **17 to 19k um2** of cells.

Measured 2026-11-20, after round 1 (D-20261118-area-cuts) and with core_top updated to the rev
11-18 contract. GHDL 7.0-dev synth + Yosys 0.70 (iic-osic-tools 2026.10) + sky130_fd_sc_hd
tt_025C_1v80, pre-placement, no buffering or fill:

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

About 2x over budget. Code-only changes that keep every contract were worth 3 to 5k um2, so
functions had to leave silicon. The options considered were: code-only (33 to 35k), lean silicon
CV with fixed gains (27 to 29k, does not fit even with the SAR rotated), and the firmware loop.

## Decision
**Firmware loop.** Silicon is the safe power-stage front end; firmware closes CV and CC.

1. cv_cc, mode_fsm and adc_sel leave silicon. Their RTL is deleted from rtl/src (kept in history
   on rtl/cvcc-modefsm and rtl/sar-spim-adcsel-dbg for rev B). Their contract drafts are marked removed.
2. DUTY_BUCK / DUTY_BOOST (10.4, dither kept) drive dpwm `d1` / `d2` directly.
3. protect watches the external ADC pair (EXT_V, EXT_I, ext_valid). UVP is armed while
   CTRL.enable = 1; UVP_LIM resets to 0, which never trips, and firmware raises it after soft start.
4. Registers removed (read 0, writes ignored, REQ-regfile-10): SCRATCH (0x01), MODE_HYST (0x0C),
   VSET (0x10), KP_V (0x12), KI_V (0x13), GAIN_BOOST (0x16), INT_LIMIT (0x17), SS_RATE (0x18),
   ADC_V (0x1D), ADC_I (0x1E), DUTY_ACT (0x23); CTRL.mode_force / loop_en / adc_sel;
   STATUS.mode_cur / ss_done / adc_valid. Kept addresses and bit positions are unchanged
   (CTRL.dither_en stays at bit 5).
5. **Simplification inside the decision:** the regfile no longer keeps applied copies of the
   shadow registers. dpwm already captures period, d1, d2 and dead time at each period start
   (REQ-dpwm-07), and the regfile copy loaded one clk after that capture, so it only added a
   period of latency and 48 FFs. A duty write now applies at the next period start.
6. Debug groups 2, 3, 5 to 7 show the external ADC and SAR codes instead of loop signals.

Unchanged: the pin map, gate_safety and every gate-safety rule, the unlock sequence, fault latching
and W1C, pin OCP, digital OCP/OVP/UVP, sar_if and the SAR handshake, spi_slave, spi_master, dpwm.

## Result
core_top after the cut: **20.0k um2, 431 FFs** (same flow as above), down from 38.0k / 697.

| Block | Area um2 |
|---|---|
| regfile | 6,078 |
| dpwm | 4,362 |
| spi_slave | 2,935 |
| spi_master | 2,390 |
| gate_safety | 1,592 |
| sar_if | 1,431 |
| protect | 865 |
| dbg_mux | 445 |

Dither costs 0.6k um2 (19.4k without it) and was kept for the extra 4 bits of duty resolution.
Harden experiment (2026-11-20, scratch only): LibreLane 3.1 with this repo's config and the die
set to the digital region (142 x 220 um, met4 max, no tile pin template). 2,406 cells, 21.3k um2
placed (incl. 400 tap cells and 226 repair buffers), 73.9 % utilization; global routing used 91 %
of resources with overflow 1,190, and detailed routing stood at about 8,200 violations after
45 min and 3,972 after 14 optimization iterations (about 2.5 days, checked 2026-11-23). **It does not fit yet**: a clean route needs about 55 to 60 % here, 4 to 5k um2 less.
Round 3 (to be decided): drop dither (about -0.9k), contract-preserving spi_slave / regfile
read-mux rework (about -1 to -1.5k), Calvin trims the macro outline to its drawn content
(about +3k um2 of cells in an L-shaped strip); then re-harden with the SAR macro placed.

## Downsides (accepted)
- The silicon CV loop was the plan's centrepiece (plan-revA scope "CV/CC"): DEV-20261120-firmware-loop.
- Loop rate is set by the MCU and the SPI. spi_slave allows SCLK up to clk/4 = 12.5 MHz
  (spi_slave contract), so a 24-bit frame is 1.92 us and one EXT_V read plus one duty write is
  about 4 us. EXT_V / SAR_V refresh once per PWM period (5 us at 200 kHz).
- No silicon boost-duty cap (it was in mode_fsm, about 0.75). Firmware must clamp DUTY_BOOST;
  WDOG_MAX and OVP remain the silicon backstops (open question for the approver).
- No VSET <= OVP_LIM clamp (D-20261117-vset-clamp): the setpoint lives in firmware. OVP still trips.
- Retires the sim points of the removed blocks and REQ-core_top-09 (silicon closed loop). A
  firmware-in-the-loop HIL test replaces it (REQ-core_top-15, limits from a model run).

## Links
- D-20261109-floorplan-budget, D-20261118-area-cuts, D-20261118-sar-macro-source (Calvin)
- docs/reviews/2026-11-17/sar-layout-options.md, issue #5
- docs/ai/contract-drafts/core_top.md, regfile.md (rev 11-20)
