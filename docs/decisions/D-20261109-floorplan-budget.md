---
id: D-20261109-floorplan-budget
title: 2x2 floorplan budget, SAR and front end in the left column, digital core on the right
status: proposed
date: 2026-11-09
author: agent (Claude Code), requested by Calvin
approver:
scope: layout, layout/digital, analog
supersedes: []
---
## Context
The digital harden (D-20261028-tt-top-integration, PR #21) needs a reserved region for the SAR, and Calvin needs a size limit for each analog block before layout starts. Until now the only area numbers were the rough table in plan-revA ("tt06-sar filled a whole 1x2"), which overstates the SAR.

Measured inputs:
- Tile outline from TT's `tt_analog_2x2.def`: 334.88 x 225.76 um (75.6k um2). Digital pins are on met4 on the top edge, x = 30.8 to 146.7 um. `ua[1]` is at x = 132.94 um and `ua[0]` at x = 152.26 um on the bottom edge. The right half of the tile has no pins.
- tt06-sar layout (`tt_um_TT06_SAR_wulffern.mag`, wulffern/tt06-sar main, read 2026-11-09): the core `SUNSAR_SAR8B_CV` has a bounding box of 131.0 x 194.6 um (25.5k um2). The tt06 wrapper adds an output latch `SUNSAR_CAPT8B_CV` (115.6 x 24.8 um) above the core and a MIM decap (19.9 x 176.4 um) beside it.

## Decision
Split the tile into a left analog column and a right digital region. All x and y are tile coordinates in um.

| Block | Owner | Region (x, y) | Max size | Area |
|---|---|---|---|---|
| SAR core, `SUNSAR_SAR8B_CV` unchanged | Calvin | x 5 to 136, y 5 to 200 | 131 x 195, fixed | 25.5k um2 |
| Keep-out halo around the SAR | Calvin | 5 um on each side | | ~3.4k um2 |
| Analog front end: input mux, N-side reference, decap, SAR clock buffers | Calvin | x 141 to 181, y 5 to 155 | 40 x 150 | 6.0k um2 |
| Gap between analog and digital | shared | x 181 to 190 | 9 wide | |
| Digital core (std cells, met4 PDN stripes) | Blake | x 190 to 332, y 3 to 223 | ~142 x 220 | ~31k um2 region |
| Pin routing strip | shared | y above ~205, x below 190 | ~20 tall | ~4k um2 |

The analog column (x below 190) gets a placement blockage, and no PDN stripes, fill or decap cells from the digital flow. The SAR output latch from the tt06 wrapper is not used; the digital core captures `D<7:0>` on DONE.

## Alternatives
- SAR on the right, digital on the left: the `ua` pins are at x = 133 and 152, so the analog routes would cross the tile.
- SAR rotated 90 degrees (195 x 131) along the bottom edge: leaves a larger, squarer digital region (about 10k um2 more). Kept as the fallback if the digital core does not fit. It costs a re-check of the SAR's pin access and power hookup.
- Keep the tt06 wrapper whole (161 x 225.76): wastes the latch and decap area and has the wrong pin set for two channels.

## Justification
- Both `ua` pins land at the boundary between the SAR and the front end, so the analog routes are short and stay away from switching logic.
- At 45 to 60% placement density the digital region holds about 14k to 19k um2 of cells. plan-revA estimates the lean controller at 20k to 58k um2, so only the low end fits. The PUF stays the first cut, and issue #5 (first real area number) decides how tight it is.
- The front-end budget is a split of the remaining space, not a TT rule. It allows about 4k um2 of decap: roughly 8 pF of MIM (2 fF/um2) or about 30 pF of MOS cap. tt06 itself placed a 3.5k um2 MIM strip beside the core, so the size is realistic.

## Keep in mind
- The SAR core is frozen. Changes go in the front end, not the core.
- If simulation shows the reference needs more than about 4k um2 of decap, do not grow the front end. Use a third analog pin for a board reference, or fall back to one differential channel.
- With the one-channel fallback (no mux, no reference) the front end shrinks to clock buffers and decap, and the digital region can start near x = 150.
- The SAR's power hookup (own met4 stripes or a tap to VDPWR/VGND) and its pin list and positions are still open; agree them before the harden config reserves the region.
- No met5 anywhere (TT analog rule). The analog macro uses met1 to met3, with met4 only for power and the `ua` pins.
- This record changes no config. `layout/digital/*/config.yaml` picks up the regions in a separate change once this is accepted.

## Links
- docs/plan/plan-revA.md (Area)
- D-20261028-tt-top-integration (proposed, PR #21); D-20261026-scope-and-hdl
- Issues #5, #6, #12, #14
- https://github.com/wulffern/tt06-sar , https://www.tinytapeout.com/specs/analog/

## Superseded by
