---
id: D-20261117-vset-clamp
title: Fix the sense full-scale windup (issue 18) with an RTL VSET clamp, keep the 15 V sense full scale
status: accepted
date: 2026-11-17
author: agent (Claude Opus 5.5), from Blake's review notes
approver: Blake
scope: rtl, regfile, protect, cv_cc
supersedes: []
---
## Context
Issue #18. With a 15 V sense full scale, the top 8-bit code is 14.94 V. If VSET is set to the top code, the error never reaches zero, the output winds up to 18.1 V, and the digital OVP can't trip because it compares the same saturated code.

## Decision
Option 2 from #18. The regfile applies `min(VSET, OVP_LIM)` (REQ-regfile-11). Firmware keeps OVP_LIM below the top ADC code. The sense divider and its 15 V full scale are unchanged.

## Alternatives
- Option 1, a 16.5 to 18 V sense full scale. Costs 10 to 20 % of LSB resolution on a SAR that now has only about 85 usable codes (#6), and it changes power-system.md and the board.
- Both options together. Not needed for the bench demo.

## Justification
The fix is one comparator and a mux on an applied register. It needs no analog or board change, and it's the simplest option on a slipping schedule (Blake, 11-17).

## Keep in mind
- The maximum regulated Vout is one OVP margin below 15 V.
- protect (REQ-protect-01) can trip only if OVP_LIM is below the top code. The host scripts must set it.

## Links
- Issue #18; docs/ai/contract-drafts/regfile.md REQ-11, protect.md

## Superseded by
