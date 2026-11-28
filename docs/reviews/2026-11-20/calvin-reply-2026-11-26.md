# Reply to Calvin: SAR macro in the top harden (2026-11-26)

Hi Calvin, the top cell with your 190 x 211 um block (calvin/sar-front-end 3b3e9d4) now routes
clean. **We fit.** Details below, then your six points in order.

## Harden result (top cell, SAR macro in, branch rtl/resize-2x2 6f0b32f)

| Check | Result |
| --- | --- |
| Detailed route | 0 violations (12 iterations) |
| Magic DRC / KLayout DRC | 0 / 0 |
| LVS | 0 (u_sar's power and signal pins, and ua[0]/ua[1], match the netlist) |
| Antenna | 0 |
| Setup / hold, all 9 corners | met: setup WS +3.23 ns, hold WS +0.12 ns |
| Std cells placed | 19.5k um2 (2,292 cells) |
| Open | max slew at the ss corner only (134 pins, limit 0.75 ns; tt and ff clean). The TT precheck doesn't check slew, but our harden gate does; it's repair tuning on the digital side and doesn't affect you. (Excluding the weak delay cells from fanout buffering made it worse: 247, so that was reverted.) |

**What I had to change to get there, and what it means for you**

1. **Placed at (0, 2.72), not (0, 0).** OpenROAD's placer refuses a fixed macro outside the
   core area, and TT's bottom margin puts the core at y 2.72 (a bottom margin of 0 puts the
   bottom met1 rail half outside the die). So the block sits one row up. Your in_vout /
   in_iout pins are 2.72 um above the ua pins; the flow bridges that with a short met4 wire.
   The top strip is then y 213.72 to 225.76.
2. **Power.** One full-height met4 stripe pair sits exactly on your strips: VDPWR x 154-157,
   VGND x 160-163, from y 0 to 225.76. They overlap your VPWR/VGND, which is the connection,
   and they are TT power pins in their own right. No other PDN metal goes over the block.
   The power check reports every shape connected, and LVS is clean.
3. **The router went into your block on met3 the first time.** It ran sar_data[6:7] near your
   MIM cap at about x 172, y 101-104 in top coordinates (capm.11 x14, capm.2b_a x1). I now
   block met1-met4 over the whole block, except:
   - a 3 um band at x 187-190 for your sar_* pins;
   - small met3/met4 windows at the two ua hookups.

   **Request:** could the LEF obstruct met1-met3 over the whole block, apart from the pins
   (`lef write -hide`, or explicit OBS)? Then nobody's flow depends on my keep-out list.
4. **The top strip is a wiring channel, not cells.** About 43 TT pins at the top edge
   (x 30-147) have to cross above your block to reach the logic. With cells in the strip they
   ran out of tracks and cut through the SAR. Now:
   - only one std-cell row is kept, empty except for its power rails and the output-pin
     buffers;
   - the rails also tie your stripe pair into the rest of the grid.

   So the strip you freed is used for wires, which is what made it fit.

## Your six points

1. **Macro in the config + harden.** Done, result above. Config:
   layout/digital/tt_um_cdbn_psu/config.yaml, pdn_cfg.tcl, tt_um_cdbn_psu.sdc on rtl/resize-2x2.
2. **ua hookup.** The flow does it:
   - ua[0] goes to in_vout and ua[1] to in_iout, with a short met4 wire each;
   - no buffers, and the resizer is told not to touch those nets;
   - LVS covers both.

   Please check them in the GDS when you run your full-chip LVS.
3. **Streamout as-is.** The flow's primary streamout is Magic, and its log says "Copying output
   for cell sar_adc_wrap from .../sar_adc_wrap.gds". It copies your GDS as-is and doesn't
   re-write it, so the 1.27 um urpm marker survives. KLayout also streams out independently
   and the two are XOR-checked. Blake will send you the top GDS from the final run for the TT
   precheck and the full-chip LVS (netlist: layout/spice/sar_adc_wrap.spice).
4. **ip/ proposal (D-20261118-sar-macro-source) and your branch.** These are Blake's call;
   agents can't edit ip/ or merge. I copied only layout/gds, layout/lef, layout/spice and
   layout/gds/NOTICE from 3b3e9d4 onto rtl/resize-2x2, byte-identical, so merging your branch
   later won't conflict on them.
5. **info.md.** tt/ is human-only. Noted: your analog sections from
   layout/docs/sar_adc_wrap/info-md-analog-draft.md go in as they are, with no PUF mention
   (the PUF was cut on 11-18 anyway).
6. **tt/ public, make export, the TT GitHub Action.** Blake (admin).

## Your corrections to the review: accepted

- R6: the tt06 clock block at x 146-171 is needed (it makes the sampling clocks from sar_clk /
  sar_start, as agreed 11-15). The review now says so.
- The 184 x 204 trim isn't reachable (the reference cap runs out to x 188.8). Taking the top
  strip is the maximum, and it's done.
