---
id: D-20261118-sar-handshake
title: SAR handshake per Calvin's v2 handoff, core drives sar_clk as a convert pulse, sar_start held high, code inverted
status: accepted
date: 2026-11-18
author: agent (Claude Opus 5.5), from Calvin's SAR block handoff (2026-11-18)
approver: Blake (2026-11-18)
scope: rtl, sar_if, regmap, core_top
supersedes: [D-20261117-sar-vout-only]
---
## Context
Calvin's handoff of the v2 SAR block (branch calvin/sar-front-end) corrects D-20261117-sar-vout-only, which assumed the tt06 clock block self-times. In fact:
- **`sar_clk` (the core's CKS) must be driven.** It runs at 4 MHz max. The ADC samples while sar_clk is high and converts while it is low, and the low phase needs at least about 260 ns (13 clk at 50 MHz).
- **`sar_start` (ENABLE) is held high,** not pulsed.
- **`sar_data[7:0]` is latched on the rising edge of `sar_done`** and stays stable until the next conversion.
- **The code runs backwards and is two's complement:** a higher voltage gives a lower code. There are about 88 codes over 0.7 to 1.75 V on in_vout.
- **`sar_ch` is tied to 0** for Vout-only.
- **Cold-corner limit:** at ff/-40C, inputs from about 1.5 to 1.65 V occasionally read 3 to 11 codes wrong with the 5 pF reference.

## Decision
Everything in D-20261117-sar-vout-only stands except the clocking. Vout only, CC is off the SAR (now in firmware, D-20261118-area-cuts), `sar_ch` = 0, and `sar_done` goes through a 2-FF synchronizer. The new handshake:

1. **`sar_start`** is 1 whenever conversions are enabled (ADC_CFG.ch_en[0] = 1 and out of reset), and 0 otherwise.
2. **`sar_clk`** is a registered core output. It idles high (sampling). At each sample strobe (once per PWM period) it goes low for `T_LOW` = 16 + 2*ADC_CFG.sar_div clk (reset 320 ns, max 920 ns), then returns high. No core flip-flop is clocked by it, so the design keeps one clock domain. It's a data output, like the gate pins.
3. **Capture:** on the synchronized rising edge of `sar_done`, capture `sar_data`. The data is stable until the next conversion. If no rising edge arrives within the low phase plus a margin (`SAR_TIMEOUT`), the sample is skipped (unchanged from before).
4. **Code mapping:** sar_if outputs an unsigned code that increases with voltage. The proposed conversion is to invert the raw two's complement code (`sar_code = NOT raw` for the order, then flip the MSB to go from signed to unsigned, so `sar_code = raw XOR 0x7F`). Calvin to confirm with two measured points.
5. **No median-of-3 filter** (area). The board's Vout sense divider maps the operating range into about 0.7 to 1.45 V on in_vout, below the cold-corner problem region. This goes to issue #18 / power-system.md.

## Alternatives
- **A continuous 4 MHz sar_clk:** needs a free-running divider. That's more toggling next to the SAR and gives no benefit at one conversion per period.
- **Median-of-3 in sar_if:** about 16 more FFs plus a comparator network. Not affordable now (D-20261118-area-cuts).

## Justification
- It matches the block as Calvin built it.
- A single low pulse per period is the smallest generator: a counter loaded at the strobe.
- sar_div becomes a silicon tuning knob for the conversion time.

## Keep in mind
- **Questions for Calvin:**
  - Confirm the code mapping.
  - Does `sar_done` fall when `sar_clk` returns high?
  - Please add DIRECTION lines to the LEF; LibreLane macro integration needs them.
- **Silicon fallback:** setting CTRL.adc_sel = 1 makes CV use the external ADC if the SAR misbehaves.

## Links
- Calvin's handoff (2026-11-18), D-20261117-sar-clock-block-v2, D-20261117-sar-vout-only, issues #6 and #18

## Superseded by
