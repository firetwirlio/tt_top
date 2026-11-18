---
id: D-20261117-sar-clock-block-v2
title: SAR block v2, tt06 clock block on its side beside the core, narrow 5 pF reference cap, pins on the x = 190 edge
status: accepted
date: 2026-11-17
author: agent (Claude Opus 5.5), from Calvin's v2 option (branch claude/project-thread-s7180k)
approver: Blake (2026-11-17); Calvin applies it
scope: analog, layout, layout/digital
supersedes: []
---
## Context
- **11-15:** Blake and Calvin chose to keep tt06-sar's clock block SUNSAR_CAPT8B_CV.
  - It generates CK_SAMPLE and CK_SAMPLE_BSSW from ENABLE (`sar_start`) and returns DONE.
  - So the core needs no SAR clock (D-20261117-sar-vout-only).
- **The problem with v1:** v1 places the clock block on top of the core, as tt06 does. That fills the top strip of the 190 x 225.76 um SAR block.
  - The TT digital pins sit on the tile's top edge at x 30.8 to 146.7, above the SAR column.
  - Their wires to the digital region (x 190 and up, D-20261109-floorplan-budget) must cross the SAR block in that top strip.
- **v2:** on 11-16 Calvin prepared a v2 option, waiting on Blake.

## Decision
Adopt v2 (Blake, 11-17). The SAR block becomes `assemble_sar_adc_wrap_v2.tcl` + `sar_wrap_route2.mag` + `narrow_sar_ref_cap.tcl` + `sar_adc_wrap_v2.lef`:

| Part | Placement (wrapper um) |
|---|---|
| Core | x 5-136, y 5-199.6 (unchanged) |
| Clock block | transposed, x 146-170.8, y 83.3-199 |
| Wiring channel | x 140-145, y 85-209 |
| Reference cap | narrowed to W 14 x L 30 x 6 (about 5 pF, was 10.9 pF), column x 171.6-187.5 |
| SAR digital pins | all on the right edge, metal3, x 188-190 |
| Top of the block (y > 208.7) | empty except the VPWR/VGND metal4 strips at x 154-157 / 160-163 |

- **Analog pins:** `in_vout` and `in_iout` stay on the bottom edge.
- **Calvin's checks:** sar_ref DRC 0. sar_adc_wrap DRC 30, all known via3.5 flags inside the tt06 core. Netgen: the v2 block matches v1. No metal5.
- **Calvin's sim** (tt corner, mux + ref + ADC):
  - 5.1 pF vs 10.9 pF codes within +-1 LSB (vref min 1.136 V vs 1.165 V).
  - A 7.4 pF case at ss/125C and ff/-40C within +-2.

## Alternatives
These are in docs/reviews/2026-11-17/sar-layout-options.md:
- v1, clock block on top
- drop the clock block and clock the SAR from the core
- rotate the SAR along the bottom edge
- the plan's single differential front end

## Justification
- It frees the only channel for the digital pin wiring without moving the core.
- It puts the SAR's digital pins on the boundary with the digital region, so the harden flow connects them with short routes.
- It's already built and checked. The cost is a smaller reference decap, and Calvin's sims show it within +-1 to +-2 codes.

## Keep in mind
- **Floorplan changes** (amends D-20261109-floorplan-budget):
  - The analog front end now spans x 137-190, y 5-209, instead of x 141-181, y 5-155.
  - The digital region still starts at x 190.
  - The tt06 output latch / clock block is used, not dropped as that record assumed.
  - The pin routing strip is y > 209 over the SAR block. The SAR LEF must leave it free of obstructions except the two metal4 power strips.
- **Calvin's follow-up:** make the v2 files the defaults, retire v1, and give Blake the final LEF/GDS for the harden.
- **Ripple check:** recheck the reference ripple with the real sample rate, which is once per PWM period on Vout only.

## Links
- Branch claude/project-thread-s7180k (commits 11a3f32, c4564ce, b7d9f5b); docs/ai/prompts/2026-11-15-sar-front-end-layout.md
- D-20261109-floorplan-budget, D-20261117-sar-vout-only, issues #6, #12, #14

## Superseded by
