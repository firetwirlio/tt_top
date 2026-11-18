---
id: D-20261117-sar-vout-only
title: tt06-sar on Vout only; CC closes on the external ADC; SAR self-timed by the tt06 clock block
status: superseded
date: 2026-11-17
author: agent (Claude Opus 5.5), from Blake's review notes
approver: Blake
scope: rtl, sar_if, cv_cc, spi_master, adc_sel
supersedes: []
---
## Context
- Issue #6: Calvin picked tt06-sar (8-bit, about 85 usable codes) with a 2-channel muxed front end.
- plan-revA fallback: if the 2-channel front end isn't clean by the SAR checkpoint, CV closes on a Vout-only SAR and CC closes on the external ADC.
- The RTL is behind schedule (RTL freeze was 11-14). Blake (11-17): "go with easiest solution, probably fallback".
- Calvin's layout (branch claude/project-thread-s7180k) keeps tt06-sar's clock block SUNSAR_CAPT8B_CV.
  - The clock block's ENABLE is driven from the `sar_start` pin, and it generates the sample and conversion clocks itself.
  - `sar_done` and `sar_data[7:0]` come back as pins.

## Decision
Take the plan's fallback on the digital side:
1. `sar_if` converts channel 0 (Vout, ua[0]) only, once per PWM period. It drives `sar_ch` = 0 at all times.
2. The CV loop closes on the SAR code. The CC loop and the Iout reading close on the external ADC through `spi_master`.
3. The core does not generate a SAR clock. `sar_if` pulses `sar_start` and waits for `sar_done`, which comes in through a 2-FF synchronizer. It then captures `sar_data` (stable while done is high) through the same synchronizer timing. The `sar_clk` pin from the clock block is not used by the core. So no derived clock is needed, and nothing in the repo needs a no-derived-clocks exception.
4. ADC_CFG keeps its fields. The SAR clock divider and ch1 enable become no-ops.

The analog side is Calvin's call. The digital interface above works both with his current 2-channel front end (ch1 wired but unused) and with a true single-channel front end.

## Alternatives
- Two SAR channels, CC on SAR ch1: needs the mux timing, back-to-back conversions and a channel-tagged sar_if, with more verification and more risk.
- Core-generated SAR clock: needs a derived-clock decision and STA work. The tt06 clock block makes it unnecessary.

## Justification
Smallest sar_if (one start, one done, one capture). It removes the mux-settling and ch0/ch1 sequencing requirements from verification, and it matches the plan's documented fallback.

## Keep in mind
- **CC quality:** CC now depends on the external ADC's rate and latency. spi_master must deliver a code at least once per PWM period, or the CC loop gains must account for it.
- **SAR range:** the SAR input range is about 0.6 to 1.8 V. The Vout sense divider must map 0 to 15 V into it (power-system.md).
- **adc_sel:** CTRL.adc_sel can still pick the external ADC for CV, which is useful on the HIL and as a silicon fallback.

## Links
- Issue #6, plan-revA "SAR plan" fallback, docs/architecture.md "SAR interface"
- D-20261109-floorplan-budget; Calvin's v2 layout: layout/scripts/assemble_sar_adc_wrap_v2.tcl

## Superseded by
D-20261118-sar-handshake (clocking corrected per Calvin's handoff; the rest is restated there).
