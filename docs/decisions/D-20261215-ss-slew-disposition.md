---
id: D-20261215-ss-slew-disposition
title: Accept the 58 slow-corner max-slew pins of the Nov 28 top harden (audit PHY-01) for rev A
status: accepted
date: 2026-12-15
author: agent (Claude Opus 5.5), requested by Calvin
approver: Calvin, for Calvin and Blake (2026-12-15, "I can accept this for both of us")
scope: layout/digital (harden result only, no RTL, config or check change)
supersedes: []
---
## Context
The Nov 28 top harden (`rtl/resize-2x2` 5779197, config 82cf292) is the build published to the
public tt/ repo. It passes the TT precheck, route/Magic/KLayout DRC, LVS and antenna, and meets
setup and hold at all nine corners (worst slack +5.19 ns setup, +0.11 ns hold). Our own harden
gate (`scripts/check_harden.py`, `design__max_slew_violation__count`) still fails on 58 pins
over the 0.75 ns max-slew limit, at the ss corner (slow cells, 100 C, 1.60 V) only. tt and ff are
clean. The TT precheck does not check slew. See docs/reviews/2026-11-28/release-readiness.md and
audit finding PHY-01 (PR 46).

History: 327 (11-25 experiment) -> 112 (long-wire buffering at 100 um) -> 134 (real top with the
SAR macro) -> 58 (post-GRT repair with a 40 % slew margin, 82cf292). The config notes put the
remaining violators on about 24 weak drivers (nor3_1, a22oi_1, ...) driving register
write-enable fanout nets. Output ports are buffered (DESIGN_REPAIR_BUFFER_OUTPUT_PORTS).

The per-pin report (how far over 0.75 ns each pin is, and which nets) is on the build server and
not in git.

## Decision
Accept the 58 pins for this design (rev A, not submitted to TTSKY26d) without another harden,
on these grounds:
1. Static timing already uses the slow transitions and still meets setup and hold at every corner,
   with +5.19 ns of setup margin at the worst corner.
2. Only the worst corner is affected; tt and ff are clean.
3. The TT precheck and the public GitHub Action pass with this build.

Residual, accepted with the rest: the pin list was not checked against the safety nets. Nobody has
yet confirmed that none of the 58 pins is on a uo_out / gate-drive output (Q1..Q4) or on the
shutdown paths from ena, rst_n, hw_kill_n or the latched fault (OCP) to the gates. Timing on those
paths is met at every corner either way. When the ss max-slew report from the Nov 28 run is
next opened (build server), check it for those nets. If any is there, fix it in the next harden
(CLAUDE.md gate-safety rules).

The harden gate itself is unchanged: `check_harden.py` keeps failing on max slew. This record is
the disposition PHY-01 asks for, not a waiver of the check.

## Consequences
- Release readiness: PHY-01 closes as "dispositioned" for rev A.
- The next project (or a reuse of PR 46) re-hardens and should close slew at the source: shorter
  max wire length (50 to 60 um), PL_RESIZER_MAX_SLEW_MARGIN, or a lower fanout limit.
- Board bring-up: no action beyond the existing plan.
