---
id: D-20261125-wdog-reset
title: WDOG_MAX resets to 271 clk (one PWM period plus margin) instead of 4095 clk
status: accepted
date: 2026-11-25
author: agent (Claude Opus 5.5), requested by Blake
approver: Blake (2026-11-25, "If that wdog max allows for the oc protection to hold do it")
scope: regmap, gate safety (default value only), firmware
supersedes: []
---
## Context
The boost-duty clamp is in firmware since D-20261120-area-cuts-round2 (kept there by Blake,
2026-11-25). If firmware holds Q3 (boost LS) on, Vin sits across the 22 uH inductor and the
current rises at Vin / L. The max-on watchdog in gate_safety is the only silicon guard that does
not need the external ADC, and at the old reset value (WDOG_MAX 0xFFF = 4095 clk = 82 us) it
lets the current grow by about 74 A at 20 V before it trips. A firmware that forgets to lower
WDOG_MAX would have no useful watchdog at all.

## Decision
WDOG_MAX.max_on (bits 11:4) resets to 0x10, i.e. WDOG_MAX = 0x0100. With the round-3 padding
(D-20261125-area-cuts-round3) the limit is 0x10 * 16 + 15 = **271 clk = 5.42 us**.

## Why 271 clk holds the protection
- **Normal operation never trips it.** At the reset PWM_PERIOD (250 clk) a gate is high for at
  most 249 clk in a period (d < period; dt_rise >= 0), then low, which restarts the counter.
  271 clk leaves 22 clk of margin. Only a gate held high across a period boundary (d >= period,
  i.e. 100 % duty) can reach 271, and that is exactly the fault to catch.
- **It bounds a stuck gate.** Extra inductor current before the trip, Vin * 5.42 us / 22 uH:
  1.2 A at 5 V, 3.0 A at 12 V, 4.9 A at 20 V (was 19 / 45 / 74 A). That is about one full-load
  current (3 A, peak about 3.6 A with ripple), so the worst case stays near 8.5 A at 20 V, where
  the board's latching hardware OCP (power-system.md, Safety) must act first anyway.
- The smallest value the 8-bit field allows above one period is 0x0F (255 clk); 0x10 keeps a
  small margin for dead-time and dither and for PWM_PERIOD up to about 270 clk.

## Downsides (accepted)
- Firmware that lengthens the PWM period (light-load frequency reduction in power-system.md) or
  runs a gate at 100 % must raise WDOG_MAX first. WDOG_MAX is locked: while enabled it needs the
  LOCK key, so the order is: disable or unlock, raise WDOG_MAX, then change PWM_PERIOD.
- 100 % buck duty (dropout) trips the watchdog after 5.4 us instead of 82 us. It tripped before
  too; firmware already has to cap DUTY_BUCK below the period (was mode_fsm's 0.95 cap).

## Links
- docs/reviews/2026-11-20/boost-clamp-risk-explained.md (the risk, written for a junior engineer)
- D-20261125-area-cuts-round3, D-20261120-area-cuts-round2, docs/power-system.md (Safety)
- REQ-gate_safety-09, REQ-core_top-16
