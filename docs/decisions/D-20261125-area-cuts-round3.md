---
id: D-20261125-area-cuts-round3
title: Area cuts round 3, leaner registers and SPI slave, fixed debug pins; dither and the firmware boost clamp kept
status: accepted
date: 2026-11-25
author: agent (Claude Opus 5.5), requested by Blake
approver: Blake (2026-11-25, "keep dither but we really need to reduce size ... the registers appear to take a lot of area"; boost clamp stays in firmware)
scope: rtl, regmap, regfile, spi_slave (implementation only), dbg_mux, core_top
supersedes: []
---
## Context
After round 2 (D-20261120-area-cuts-round2) core_top was 20.0k um2 (431 FFs) and a harden in the
142 x 220 um digital region beside Calvin's SAR did not route: 73.9 % utilization, global-route
overflow, 3,972 DRC violations after 14 detailed-route iterations. A clean met1 to met4 route
needs about 55 to 60 %, about 4 to 5k um2 less. Blake asked to keep dither and cut registers.

Each register bit costs about 36 um2, not 25: a reset flip-flop plus the 2:1 hold mux that
keeps its value between writes (163 mux2 cells, 1.8k um2, in the round-2 netlist).

## Decision
1. **spi_slave, implementation only** (approved contract unchanged): one 23-bit shift register
   carries the address, the write data and the MISO data. addr and wr_data are read from it
   while wr_en is high (it is frozen after the 24th edge); rd_data loads into its top 16 bits
   for MISO. One flip-flop marks a read frame. 76 -> 38 FFs.
2. **8-bit limit and watchdog fields.** OVP_LIM, UVP_LIM, OCP_LIM and WDOG_MAX keep bits 11:4
   of the 12-bit value; firmware still writes 12-bit numbers and bits 3:0 read 0. core_top pads
   them back to 12 bits: OVP, OCP and WDOG with 1111 (trip above code*16 + 15), UVP with 0000
   (trip below code*16). Reset values keep their meaning (OVP/OCP never trip, UVP never trips,
   watchdog 4095 clk). Limit resolution is 16 codes (0.4 % of full scale), watchdog 16 clk
   (0.32 us). protect and gate_safety are unchanged and keep 12-bit ports.
3. **Fixed debug pins.** dbg_mux and DBG_MUX (0x30) are removed. uio[7:1] show sar_clk,
   sar_done (raw from the macro, observation only), sar_valid, sample_strobe, period_end,
   ext_valid and enabled: the SAR and ADC timing Calvin needs at bring-up. The old groups mostly
   repeated uo[7:1].
4. **ADC_CFG.ch_en is 1 bit** (bit 15 was a no-op).
5. **Kept on purpose:** dither (Blake), the boost clamp in firmware (Blake), PWM_PERIOD,
   DEADTIME, ADC_CFG.sample_point and sar_div (silicon tuning for the SAR and the power stage),
   the 2-FF synchronizers on every async input (hard rule), the exact-clock watchdog counters.

## Result
core_top 20.0k -> **16.9k um2**, 431 -> **364 FFs** (GHDL + Yosys 0.70, sky130_fd_sc_hd tt,
pre-placement). regfile 6.1k -> 5.1k, spi_slave 2.9k -> 1.7k, dbg_mux 0.45k -> 0.
Harden experiment (142 x 220 um die, repo config): 18.1k um2 placed at 62.8 %, global route 43 %
with 0 overflow, detailed route 0 violations after 6 iterations, Magic/KLayout DRC, LVS and antenna 0,
setup and hold met at every corner. It fits. Open: 327 max-slew violations at the ss corner
(112 with DESIGN_REPAIR_MAX_WIRE_LENGTH 100), to close in the real top-cell harden.

## Alternatives not taken (still available)
- Combinational regfile read (drop the 16-bit rd_data register, about -0.6k): needs spi_slave
  to hold addr for the clk after rd_en, which its approved contract does not promise.
- Narrower dpwm comparators or a prescaled watchdog: about -0.5k each, but they change the
  approved dpwm behaviour or the exact-clock watchdog (gate safety).
- Drop dither (-0.6k, kept by Blake), fixed PWM_PERIOD (about -0.7k), fixed sar_div.
- Calvin trims the macro outline to its drawn content (about +3k um2 of cells).

## Links
- D-20261120-area-cuts-round2, D-20261109-floorplan-budget
- docs/ai/contract-drafts/core_top.md, regfile.md (rev 11-25), dbg_mux.md (removed)
