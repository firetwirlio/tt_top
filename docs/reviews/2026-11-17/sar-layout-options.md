# SAR block layout: chosen v2 and the four alternatives

For Blake's review, 2026-11-17. Decision: D-20261117-sar-clock-block-v2 (v2 accepted).
Sources: Calvin's branch `claude/project-thread-s7180k`, D-20261109-floorplan-budget,
plan-revA "SAR plan", and the commit notes of 11-15 and 11-16.

## The problem in one picture
```
 tile top edge: digital pins at x 30.8 .. 146.7  (above the SAR column)
 +---------------------------------------------- y 225.76 -----------+
 | [v1: clock block here, y ~188-213]  <- only wiring channel        |
 |  SAR core                 | front end   |  digital core            |
 |  x 5-136                  | x 137-190   |  x 190-332               |
 |  y 5-200                  |             |                          |
 +--- ua[1] x 133 -- ua[0] x 152 ---------------------- y 0 ----------+
```
The digital pins sit above the SAR, but the logic is on the right. Every pin wire has to
cross the SAR block's top strip. In v1 the clock block fills that strip.

## Options at a glance

| # | Option | Unblocks pin routing | Analog rework | Digital rework | Risk | Calvin's status |
|---|---|---|---|---|---|---|
| **A** | **v2: clock block beside the core (chosen)** | Yes, top strip free; SAR pins on the x = 190 edge | None, already built | None | Low: ref cap 10.9 to 5 pF, codes within +-1 (tt) and +-2 (corners) | Built, DRC/LVS-equivalent, simulated |
| B | v1: clock block on top (as tt06) | No: digital pins must route over the clock block, or the block gets a hole | None | Hard: met4-only routing over analog, or a custom route | Medium/high: routing congestion, noise coupling into the SAR | Built, the current default files |
| C | Drop the clock block; the core makes CK_SAMPLE / CK_SAMPLE_BSSW and captures D on DONE | Yes | Remove the clock block, rewire the core pins | sar_if generates the sample clocks: a derived clock, which needs a decision record and STA across the block | Medium/high: tt06's self-timed sampling is replaced by untested logic | Not built (the floorplan record assumed it) |
| D | Rotate the SAR 90 degrees along the bottom edge | Yes: SAR along the bottom, digital above, about 10k um2 more digital area | Large: reassemble the whole block, redo pin access, power hookup and LEF | New floorplan config | High at this date: redoes days of layout | Not built (floorplan fallback) |
| E | Plan fallback: single differential front end on Vout (no mux, no 1.2 V reference) | Yes: the front-end column frees up, so the clock block can go there | Remove the mux and ref, a new differential input; ua[1] becomes Vout- | None (already Vout-only per D-20261117-sar-vout-only) | Medium: the board sense changes to differential, and the mux/ref work is thrown away | Not built |

## When to switch away from v2
- **To B:** never, unless the harden can route met4 over the SAR's top strip with no obstructions, and Calvin confirms that's safe for noise. It's only worth it if v2 fails LVS or DRC in the final top-level check.
- **To C:** only if the clock block itself misbehaves in sim with our timing, for example sample time vs the PWM edge. It costs a derived-clock decision and the most digital risk.
- **To D:** only if the digital core doesn't fit the x 190 to 332 region at harden (issue #5 area number). It gains about 10k um2 but redoes the layout. Cutting the PUF first is cheaper (DEV-20261117-drop-puf, proposed).
- **To E:** if the 5 pF reference shows too much kickback error at real corners, or the mux leaks between channels. It also makes sense if the board team prefers a differential Vout sense. The digital side doesn't change.

## What v2 still needs
1. Calvin makes the v2 scripts and LEF the defaults and retires v1.
2. The SAR LEF keeps y > 208.7 free of obstructions apart from the metal4 strips at x 154-157 and 160-163.
3. The harden config places the SAR macro at the tile's left edge, with a placement blockage over x < 190 and pins to x = 190 (a separate layout/digital change once the LEF is final).
4. Recheck the reference ripple at one Vout conversion per PWM period.
