---
id: DEV-20261117-drop-puf
title: Cut the std-cell PUF from rev A silicon
status: accepted
date: 2026-11-17
author: agent (Claude Opus 5.5), drafting contracts at Blake's request
approver: Blake (2026-11-18)
plan_section: docs/plan/plan-revA.md "In silicon (due 11-25)": Std-cell PUF; "Freeze dates" 11-18 (PUF dropped here if area is short)
---
## Deviation
Rev A ships without the PUF. No ring oscillators, counters or response logic go into rtl/src.
- The regmap is unchanged. PUF_CNT_A, PUF_CNT_B and PUF_RESP read 0. PUF_CTRL and CTRL.puf_en stay as plain read/write storage that drives nothing (core_top draft REQ-core_top-06, -07).
- No PUF contract is written. The HIL "stubbed counters" row in architecture.md is dropped too.

## Why
- The plan already names the PUF as the first cut, droppable at the 11-18 final harden ("Rules: no parallel multipliers, narrow registers, PUF is the first cut").
- The RTL is behind (feature freeze was 11-14). Blake (11-17): cut scope, go with the simplest solution.
- Area: D-20261109-floorplan-budget gives the digital region about 14k to 19k um2 of cells. That is only the low end of the lean controller estimate (20k to 58k um2) before any PUF (4k to 11k um2).
- Ring oscillators are combinational loops. They would need STA/lint exceptions and their own verification, and they can't be checked on the FPGA HIL.

## Impact
- Silicon loses the PUF demo. The CV/CC PSU demo is unaffected.
- Keeping the registers avoids a regmap change, which would regenerate regmap views and touch the host scripts. A later rev can remove them or re-add the PUF behind the same addresses.
- info.md must not claim a PUF.

## To close
Blake accepts or rejects. If accepted, set status accepted, and later update architecture.md's block diagram and HIL table (a doc-only change).


Accepted by Blake 2026-11-18, and extended by D-20261118-area-cuts: the PUF registers are removed from the regmap, not kept as plain storage.
