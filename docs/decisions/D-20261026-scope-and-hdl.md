---
id: D-20261026-scope-and-hdl
title: Silicon scope cuts, SAR is a Must, VHDL core to Verilog netlist, HIL pre-tapeout, lean core in 2x2
status: accepted
date: 2026-10-26
author: Blake
approver: Blake
scope: rtl, analog, layout, hil
supersedes: []
---
## Context
The 10-26 adversarial review found the scope was roughly 3x what fits in 30 days, with no decision on whether analog was required.

## Decision
- Accept the reviewer's scope cuts except the PUF, which stays and can be dropped at final harden.
- The SAR is a Must; there is no digital-template fallback.
- The core is written in VHDL and converted to a Verilog netlist for LibreLane.
- FPGA HIL happens before tapeout.
- 1x2 is ruled out on area; a lean core is required.

## Alternatives
Keeping the SAR as stretch with a digital-template fallback. A native LibreLane VHDL flow or a Verilog core. A 1x2 tile.

## Justification
Recorded in the plan-revA decisions log. The area table in plan-revA shows tt06-sar fills a whole 1x2; a 2x2 leaves ~22k-39k um2 for the core.

## Keep in mind
- No parallel multipliers or wide registers in rtl/src; the PUF is the first cut.
- If VHDL-to-Verilog conversion fails at the 11-01 gate, the ASIC core moves to Verilog that day.
- Cut items (delay line, PFM, efficiency loop, third loop, ...) are firmware or post-tapeout.

## Links
- docs/plan/plan-revA.md (Scope, HDL, Area)
- docs/reviews/review-2026-10-26.md

## Superseded by
