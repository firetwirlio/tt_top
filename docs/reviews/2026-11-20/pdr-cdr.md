# ttsky26d-psu digital core: PDR/CDR (firmware loop, rev 11-20, round 3 on 11-25)

Review copy committed 2026-11-23 for Blake. Live doc (same content, diagram rendered):
https://claude.ai/artifact/KQNWmogmA6caScjT8MfoKa

Branches: RTL and docs `rtl/resize-2x2` (draft PR #43), benches `verif/resize-2x2` (draft PR #44).
Records: docs/decisions/D-20261125-area-cuts-round3.md, docs/decisions/D-20261120-area-cuts-round2.md, docs/plan/deviations/DEV-20261120-firmware-loop.md,
docs/ai/contract-drafts/core_top.md and regfile.md (rev 11-20).

## Round 3 update (2026-11-25): it fits

Round 3 (D-20261125-area-cuts-round3) takes core_top from 20.0k to 16.9k um2 (431 -> 364
flip-flops). The same 142 x 220 um harden experiment now routes with zero DRC errors.

**What changed.** Dither and the firmware boost clamp were kept, as you asked.

- **spi_slave, implementation only.** One shift register carries the address, the write data
  and MISO: 76 -> 38 flip-flops, 2.9k -> 1.7k um2. Its approved contract is unchanged.
- **8-bit limit and watchdog fields.** OVP_LIM, UVP_LIM, OCP_LIM and WDOG_MAX store bits 11:4.
  Firmware still writes 12-bit values. Trips land on 16-code (0.4 %) and 16-clk (0.32 us) steps.
  - core_top pads OVP, OCP and WDOG with 1111 and UVP with 0000.
  - protect and gate_safety are unchanged.
- **Fixed debug pins.** dbg_mux and DBG_MUX are gone. uio[7:1] show sar_clk, raw sar_done,
  sar_valid, sample_strobe, period_end, ext_valid and enabled: the SAR timing Calvin needs at
  bring-up. The old groups mostly repeated uo[7:1].
- **ADC_CFG.ch_en** is 1 bit.

Each register bit costs about 36 um2, not 25: a reset flip-flop plus the 2:1 hold mux that
keeps its value between writes. That is why the register cuts paid off more than the
flip-flop count suggests.

| Harden in 142 x 220 um (met1 to met4) | Round 2 (20.0k) | Round 3 (16.9k) |
| --- | --- | --- |
| Placed std cells (taps and repair buffers included) | 21.3k um2, 73.9 % | **18.1k um2, 62.8 %** |
| Global route | 91 % used, overflow 1,190 | **43 % used, overflow 0** |
| Detailed route | 3,972 violations after 14 iterations | **0 after 6 iterations** |
| Magic / KLayout DRC, LVS, antenna | not reached | **0 / 0 / 0 / 0** |
| Setup / hold (all corners) | not reached | **met** (setup WS 1.02 ns, hold WS 0.11 ns) |
| Max slew (limit 0.75 ns) | not reached | 327 violations, ss corner only. With `DESIGN_REPAIR_MAX_WIRE_LENGTH: 100` (and the GRT one): **112**, max_ss only, everything else still clean (63.7 %, setup WS 1.41 ns) |

**Still to do before tapeout**
- Close the slow-corner slew in the real top-cell harden. Long-wire buffering at 100 um took it from 327 to 112; the rest are weak gates on long nets. Next knobs: wire length 50 to 60 um, or `PL_RESIZER_MAX_SLEW_MARGIN`. `DESIGN_REPAIR_MAX_SLEW_PCT` 30 or 40 crashed OpenROAD in RepairDesignPostGPL twice, at the same iteration.
- Harden the real top cell, with the SAR macro placed and the x < 190 blockage (Q12). The
  experiment used a bare 142 x 220 um die with automatic pin placement.
- In the real top cell, the TT pins sit on the top edge above the SAR, so their routes cross
  the free strip above y 211 (Calvin's final 190 x 211 um block). That strip is now also
  open for cells.

## Top-cell harden with Calvin's SAR macro (2026-11-26): it fits

The real top cell, with Calvin's final 190 x 211 um block placed, routes clean (rtl/resize-2x2
6f0b32f). Reply to Calvin with the details: [calvin-reply-2026-11-26.md](calvin-reply-2026-11-26.md).

| Check | Result |
| --- | --- |
| Detailed route | 0 violations (12 iterations) |
| Magic DRC / KLayout DRC | 0 / 0 |
| LVS (SAR power, signals, ua[0]/ua[1]) | 0 |
| Antenna | 0 |
| Setup / hold, all corners | met: +3.23 ns / +0.12 ns |
| Std cells placed | 19.5k um2 |
| Max slew | 134 pins at the ss corner only (tt, ff clean) |

How it was made to fit and route:
- SAR at (0, 2.72), one row up, because the placer needs the fixed macro inside the core.
- A full-height VDPWR/VGND stripe pair on the SAR's own power strips (x 154-163); custom pdn_cfg.tcl.
- met1-met4 keep-outs over the SAR. The router had touched a MIM cap on met3. The keep-outs leave
  a 3 um band for the sar_* pins and windows at the ua hookups.
- The strip above the SAR is a wiring channel for the ~43 top-edge TT pins: one empty rail row,
  and no input-port buffers.
- An SDC bound of 25 ns on the async forced-off paths (rst_n / ena / ocp_n / hw_kill_n ->
  uo[4:1]). Default IO timing treated them as clocked.

Open: ss-corner slew. Tried: repair slew margin 30 / 40 % (OpenROAD crashed), wire length
100 um (helps, kept), excluding clkdlybuf4s (worse, reverted). Next: wire length 50-60 um,
PL_RESIZER_MAX_SLEW_MARGIN, or a lower MAX_FANOUT_CONSTRAINT on its own.

## Boost clamp in firmware: the risk in detail (Q9, decided: firmware)

The silicon 0.75 boost-duty cap lived in mode_fsm and only acted in closed loop. Now nothing in
silicon limits DUTY_BOOST. The digital interlock prevents simultaneous gate commands on
one leg. A direct reversal between the two continuous-drive endpoints can omit blanking.
Physical switch turnoff and driver interlock still require board qualification.

**1. Q3 held on (DUTY_BOOST >= PWM_PERIOD, a firmware bug or a corrupted write).** In boost
mode Q1 is also on, so the full Vin sits across the inductor (L = 22 uH). The current ramps at
Vin / L. gate_safety stops it only when the watchdog trips, after WDOG_MAX + 1 clk.

| Vin | di/dt | Extra current at the pre-November 25 reset (4095 clk ≈ 82 µs) | At the current reset (271 clk = 5.42 µs) |
| --- | --- | --- | --- |
| 5 V | 0.23 A/us | about 19 A | about 1.2 A |
| 12 V | 0.55 A/us | about 45 A | about 3.0 A |
| 20 V | 0.91 A/us | about 74 A | about 4.9 A |

The original 4095-clock interval allowed the modeled current to exceed the intended operating range.
Board protection must also handle the current rise within the shorter interval.

- **Pin OCP (ui[4], ocp_n), the only sub-microsecond guard.** A board comparator on the switch or
  inductor current forces Q1..Q4 low combinationally (REQ-gate_safety-04), with no firmware
  involved. On this board it is mandatory.
- **Digital OCP.** It uses EXT_I once per period and needs 2 consecutive pairs: at least 10 us.
- **The watchdog** limits consecutive high clocks on Q1 and Q3. The November 25 revision resets to 271 clocks.

**2. Boost duty too high but below 100 % (for example 0.9 instead of 0.75).**
- The ideal gain 1/(1-D) climbs past 4, and Vout runs toward 10 x Vin.
- OVP (EXT_V, 2 consecutive pairs, 10 to 15 us) and OCP catch it.
- Overshoot grows with how fast Vout rises in those 10 to 15 us.
- Both checks depend on the external ADC; without it there is no OVP.

**What makes the firmware-only clamp acceptable.**
1. **Firmware clamps in one place.** A single function writes DUTY_BOOST and clamps it to
   0.75 x PWM_PERIOD (187 counts at 250).
2. **Firmware sets the guards before enabling.** WDOG_MAX = 0x0100 (271 clk, just over one
   period), plus OVP_LIM and OCP_LIM, all before the unlock + enable. It never raises
   PWM_PERIOD without first raising WDOG_MAX, which is locked and needs the key while enabled.
3. **The board fits the ocp_n comparator.**
4. **Watchdog encoding since November 25.** Readback returns bits 11:4 in place with
   four low zeros. The high-time limit in clocks is the readback value plus 15.
   A sustained high command trips on the following clock.

   | Register readback | High-time limit | Trip clock |
   |---|---:|---:|
   | `0x0100` (current reset) | 271 | 272 |
   | `0x0110` | 287 | 288 |
   | `0x0FF0` (former reset encoding) | 4095 | 4096 |

   [Watchdog reset decision](../../decisions/D-20261125-wdog-reset.md)

## HIL firmware loop rate and tolerance (Q8): the options

**How the numbers were made.** I ran the repo's power-stage model (hil/model):
- with a scratch wrapper that runs the existing PI every K PWM periods;
- with KI and the soft-start rate scaled by K, so their per-millisecond effect is unchanged;
- with gains otherwise not retuned;
- with feedback from the 12-bit external ADC and a 2-period apply delay;
- at the model's standard 10 -> 90 -> 10 % load step at each operating point.

The wrapper is not committed.

| K (periods per update) | Loop rate | MCU time budget per update | Stable at all 3 OPs | Dip buck / bb / boost (V) | Boost settle (ms) |
| --- | --- | --- | --- | --- | --- |
| 1 | 200 kHz | 5 us (SPI alone takes about 4 us) | yes | 1.69 / 1.46 / 1.85 | 3.8 |
| 4 | 50 kHz | 20 us | yes | 1.67 / 1.49 / 1.87 | 3.9 |
| 10 | 20 kHz | 50 us | yes | 1.67 / 1.38 / 1.91 | 4.0 |
| 20 | 10 kHz | 100 us | yes | 1.72 / 1.39 / 1.99 | 4.2 |
| 40 | 5 kHz | 200 us | **no**: boost never settles | - | - |

**What the table shows.**
- Down to about 10 kHz the firmware loop costs almost nothing. The load-step dip of 1.4 to 2.0 V
  is set by the 47 uF output capacitor, not by the loop.
- The loop breaks between 10 and 5 kHz, in boost first: the boost right-half-plane zero limits
  the bandwidth anyway.
- At K = 10, buck shows a 285 mV peak-to-peak limit cycle, against 113 mV at K = 1. Its mean
  error is still 6 mV. Firmware gains should be retuned per rate with design.tune().

**Options**

- **A. K = 4 (50 kHz).** Matches the silicon loop's numbers. It needs SPI with DMA on a fast
  MCU (Cortex-M4 class, 80 MHz or more), with 16 us of compute after the 4 us of SPI.
- **B. K = 10 (20 kHz), recommended nominal.** Within about 5 % of the silicon loop. Any MCU
  can do it, and the SPI takes 8 % of the budget.
- **C. K = 20 (10 kHz).** The slow-MCU corner; still meets the limits below.
- **D. Host over UART (1 kHz or slower).** Does not hold boost. Useful only for steady-state
  smoke tests.

**Proposed REQ-core_top-15 limits.** Run at K = 10, and also at K = 20, at all three OPs:
- stable, and the final mode matches the OP;
- mean Vout over 16 periods within +-117 mV of VSET after soft start (the old silicon-loop
  limit; the model gives -6 / -43 / -79 mV at K = 10);
- 10 -> 90 % load-step dip <= 2.2 V;
- settle <= 5 ms;
- run limits: 3600 periods for soft start, 7500 total.

These have about 10 % margin over the model at K = 20, because the HIL plant RTL is not the
Python model. Once you confirm, REQ-15 gets these limits and the HIL sim point can be written.

## Summary (rev 11-20, before round 3)

Kept as reviewed on 11-23; the round 3 section above supersedes its fit verdict and decisions 1 and 2.


The firmware-loop cut halves the digital core, from 38.0k to 20.0k um2, and every contract bench
passes. But the first harden beside Calvin's SAR still fails to route, so one more small round of
cuts, or more floor, is needed before tapeout.

**What changed (D-20261120-area-cuts-round2, accepted 2026-11-20).**

- cv_cc, mode_fsm and adc_sel left silicon. Firmware now owns CV, CC, soft start, mode choice and the boost clamp.
- DUTY_BUCK / DUTY_BOOST drive the DPWM directly; protect watches the external ADC.
- The register map went from 29 to 18 registers. Every kept address is unchanged.
- The regfile's duplicate shadow copies are gone; dpwm already applies at each period start.
- Gate safety, the pin map and every safety rule are unchanged.

**Where it stands.**

| Item | Result |
| --- | --- |
| Synthesized area | 20.0k um2, 431 flip-flops (was 38.0k, 697) |
| Budget beside the SAR | 17 to 19k um2 of cells in x 190 to 332 |
| Harden in a 142 x 220 um die | 73.9 % utilization; after 14 detailed-route iterations (about 2.5 days) still 3,972 DRC violations: **does not fit yet** |
| Contract benches | 9 / 9 sim points, 505 checks, all PASS (xsim) |
| make quick | 5 / 5 PASS |

**Decisions for you.**

1. Round 3 to close the last 4 to 5k um2 (Risks, R1). Recommended:
   - drop dither (about -0.9k);
   - a contract-preserving rework of spi_slave and the regfile read mux (about -1 to -1.5k);
   - ask Calvin to trim the macro outline to its drawn content, so digital gains an L-shaped
     strip (about +3k um2 of cells).
2. Boost clamp: firmware only, or a fixed silicon clamp (Q9).
3. Approve the core_top and regfile contract drafts (rev 11-20) and retire the removed blocks' sim points (Q10, Q11).
4. Firmware loop rate and tolerance for the HIL test (Q8).

## Scope and requirements

Rev A silicon is now the safe power-stage front end: PWM, gate safety, protection and both ADC
interfaces. The control loop (CV and CC) runs in firmware.

| Function | Rev A plan (plan-revA) | After 11-20 | Where it runs |
| --- | --- | --- | --- |
| 2-leg DPWM, dead time, 4-bit dither | silicon | unchanged | silicon (dpwm) |
| Gate safety: forced-off, leg interlock, max-on watchdog | silicon | unchanged | silicon (gate_safety) |
| Pin OCP (ocp_n), hw_kill_n | silicon | unchanged | silicon |
| OVP, UVP, digital OCP | silicon | unchanged; now on the external ADC pair | silicon (protect) |
| On-chip 8-bit SAR on Vout (ua[0]) | silicon | unchanged | SAR macro + sar_if |
| External 12-bit ADC (Vout, Iout) | silicon | unchanged | spi_master |
| SPI register file, unlock key | silicon | 18 registers (was 29) | regfile |
| CV PI loop, soft start | silicon | **moved** | firmware |
| Mode choice buck / buck-boost / boost | silicon | **moved** | firmware |
| CC loop | firmware since 11-18 | unchanged | firmware |
| Boost duty cap (about 0.75) | silicon (mode_fsm) | **moved** | firmware; WDOG_MAX and OVP stay as silicon backstops |
| VSET <= OVP_LIM clamp | silicon | **moved** | firmware; OVP still trips in silicon |
| PUF | silicon | dropped 11-18 | none |

**Firmware owns** the setpoint, PI gains, soft start, mode choice, the boost clamp and CC. It reads
SAR_V / EXT_V / EXT_I and writes DUTY_BUCK / DUTY_BOOST. The reference is the existing Python
controller in `hil/model/psumodel/controller.py`.

**Silicon still guarantees** that no firmware bug can:
- drive both switches of a leg;
- hold a gate on past WDOG_MAX;
- run past OVP, UVP or OCP.

## Floorplan and area

Calvin's SAR block is frozen (layout as of 2026-11-18, GDS fix 2026-11-19). It fixes the digital
region at x 190 to 332 um, about 31k um2 of floor and 17 to 19k um2 of cells.

**What Calvin handed off.** Branch `calvin/sar-front-end` 90b1f05. Notes are in
`layout/docs/sar_adc_wrap/handoff-2026-11-18.md` and `handoff-update-2026-11-19.md` on branch
`claude/project-thread-s7180k`.

| Item | Value |
| --- | --- |
| Block | `sar_adc_wrap`, 190.00 x 225.76 um, placed at tile x 0 to 190 |
| Tile | 334.88 x 225.76 um (TT analog 2x2) |
| Digital pins of the SAR | met3 on the x = 190 edge: sar_data[7:0], sar_clk, sar_start, sar_done, sar_ch |
| Analog pins | in_vout to ua[0] (x 151 to 153), in_iout to ua[1] (wired, unused) |
| Power | VPWR met4 x 154 to 157, VGND met4 x 160 to 163; no digital met4 stripes over the block |
| Free routing | strip above y 208.7 across the block, for the top-edge TT pins at x 30.8 to 146.7 |
| Checks | TT Magic DRC 0, KLayout BEOL/FEOL/offgrid 0, no met5 |
| Streamout | copy the macro GDS as-is (urpm marker must stay 1.27 um); run KLayout FEOL on the final top GDS |

**Digital budget.** The region x 190 to 332, y 3 to 223 is about 142 x 220 um = 31k um2. At 55 to
60 % placement density it holds 17 to 19k um2 of standard cells (D-20261109-floorplan-budget).

**Before the cut** (2026-11-20, pre-placement, sky130_fd_sc_hd tt): core_top = **38.0k um2, 697
flip-flops**, about 2x over. The flip-flops alone were 17.5k um2.

## Architecture

The chip is a register-programmed PWM with a hard safety path. The MCU reads the ADC codes and
writes the duties over SPI.

```
 Firmware closes the loop; silicon keeps the PWM and every safety path

 +--------------+      +-------------+      +-------------+ duty +-------------+
 | MCU firmware |<---->|  spi_slave  |<---->|   regfile   |----->|    dpwm     |
 | CV, CC, soft |      | 24-bit SPI  |  +-->| 18 regs,    |      | 2 legs, DT, |
 | start, mode  |      +-------------+  |   | unlock      |      | dither      |
 +--------------+                       |   +-------------+      +-------------+
                                        |          | limits, enable      | pwm_q
 +--------------+      +-------------+  |   +------v------+ fault  +------v------+
 | External ADC |<---->| spi_master  |--+-->|   protect   |------->| gate_safety |<-- ocp_n,
 | board, 12-bit|      | 1 frame per |  |   | OVP UVP OCP |        | interlock,  |    hw_kill_n
 | V and I      |      | PWM period  |  |   +-------------+        | watchdog    |
 +--------------+      +-------------+  |                          +-------------+
                                        | SAR_V, EXT_V, EXT_I             | Q1..Q4
 +--------------+      +-------------+  | codes to the regfile     +------v------+
 | SAR macro    |----->|   sar_if    |--+                          | Gate pins   |
 | Calvin, 8-bit|      | handshake,  |                             | Q1..Q4,     |
 | Vout         |      | 2-FF sync   |                             | fault_n     |
 +--------------+      +-------------+                             +-------------+
```

The regfile also drives `enable` and WDOG_MAX into gate_safety. The pins ocp_n and hw_kill_n go
straight into gate_safety: 2-FF synced, plus the combinational forced-off path.

**Firmware loop timing.**

| Step | Time | Source |
| --- | --- | --- |
| PWM period, one SAR and one external-ADC conversion each | 5 us (200 kHz, PWM_PERIOD 250) | regmap reset, spi_master contract |
| One SPI frame at the max SCLK clk/4 = 12.5 MHz | 1.92 us (24 bits) | spi_slave contract |
| Read EXT_V, then write DUTY_BUCK | about 4 us | 2 frames |
| A duty write takes effect | next period start (at most 5 us) | dpwm REQ-07, regfile REQ-05 |
| Fastest possible loop | one update per PWM period | bounded by the ADC refresh |

The realistic rate is set by the MCU's PI step, likely 10 to 50 kHz (one update per 4 to 20
periods). REQ-core_top-15 asks for a model run at that rate before limits are set.

**Duty format.** DUTY_BUCK and DUTY_BOOST are 10.4: a 10-bit count of clk plus a 4-bit dither
fraction spread over 16 periods. At 250 counts per period the integer step is 0.4 % of duty, and
dither gives 0.025 %.

## Register map

This historical table records the November 20 register map. [Round-three watchdog encoding and pin measurements](../../../fw/README.md#round-three-watchdog-encoding) give the present watchdog settings. Round 3 (above) narrows WDOG_MAX and the three limits to bits 11:4, makes ADC_CFG.ch_en 1 bit and removes DBG_MUX (0x30): 17 registers.

The map drops from 29 to 18 registers. Every kept register keeps its address and bit positions.
Every removed address reads 0 and ignores writes (REQ-regfile-10). Source: `rtl/regmap/regmap.yaml`,
regenerated with `scripts/regmap_gen.py`.

| Addr | Register | Fields | Access | Notes |
| --- | --- | --- | --- | --- |
| 0x00 | ID | version 8, chip 8 | ro | 0x2601 |
| 0x02 | CTRL | enable (bit 0), dither_en (bit 5, reset 1) | rw | enable needs the unlock key; bits 1 to 4 now read 0 |
| 0x03 | STATUS | fault_ocp, fault_ovp, fault_uvp, fault_wdog, fault_kill (bits 0 to 4) | w1c | read straight from the owning blocks; no RO bits now |
| 0x04 | LOCK | key 16 | wo | 0xA5C3 |
| 0x08 | PWM_PERIOD | period 10 (reset 250) | rw, shadow | applied by dpwm at period start |
| 0x09 | DUTY_BUCK | integer 10, dither 4 | rw, shadow | the firmware loop's output |
| 0x0A | DUTY_BOOST | integer 10, dither 4 | rw, shadow | firmware must clamp (no silicon 0.75 cap) |
| 0x0B | DEADTIME | rise 5, fall 5 (reset 5 = 100 ns) | rw, shadow, locked | |
| 0x0D | WDOG_MAX | max_on 12 (reset 4095) | rw, locked | max gate-high time, clk |
| 0x19 | OVP_LIM | code 12 (reset 0xFFF) | rw | on EXT_V |
| 0x1A | UVP_LIM | code 12 (reset 0) | rw | on EXT_V, armed while enabled |
| 0x1B | OCP_LIM | code 12 (reset 0xFFF) | rw | on EXT_I |
| 0x1C | ADC_CFG | sample_point 10, sar_div 4, ch_en 2 | rw | ch_en[1] is a no-op |
| 0x1F | SAR_V | code 8 | ro | raw XOR 0x7F |
| 0x21 | EXT_V | code 12 | ro | |
| 0x22 | EXT_I | code 12 | ro | |
| 0x24 | RAW_IN | ext_cmp, ocp_n, hw_kill_n, test_mode | ro | 2-FF synced pins |
| 0x30 | DBG_MUX | sel 4 | rw | groups in the core_top contract |

**Removed on 11-20:**
- Registers: SCRATCH 0x01, MODE_HYST 0x0C, VSET 0x10, KP_V 0x12, KI_V 0x13, GAIN_BOOST 0x16,
  INT_LIMIT 0x17, SS_RATE 0x18, ADC_V 0x1D, ADC_I 0x1E, DUTY_ACT 0x23.
- Fields: CTRL.mode_force, loop_en, adc_sel; STATUS.mode_cur, ss_done, adc_valid.

Removed 11-18 and still gone: ISET 0x11, KP_I 0x14, KI_I 0x15, SAR_I 0x20, PUF 0x28 to 0x2B.

**Shadow change.** The regfile no longer holds a second, applied copy of the four shadow registers:
- dpwm already captures them at every period start (REQ-dpwm-07);
- the old copy loaded one clk after that capture, so it only added a period of latency and 48 flip-flops.

A duty write now lands at the next period start.

## Gate safety and fault handling

No gate-safety rule changed. gate_safety, its contract and the pin path are untouched, and the
firmware loop sits entirely upstream of them.

| Rule (CLAUDE.md / architecture.md) | Enforced by | Requirement | Changed 11-20? |
| --- | --- | --- | --- |
| Q1..Q4 low combinationally on ena = 0, rst_n = 0, hw_kill_n = 0, ocp_n = 0 | gate_safety, last AND before the pins | REQ-gate_safety-01 to 04, REQ-core_top-04 | No |
| Q1..Q4 low while any fault is latched | gate_safety | REQ-gate_safety-10 | No |
| HS and LS of a leg never high together, even if pwm_q asks | dpwm dead time + gate_safety interlock | REQ-dpwm-03, REQ-gate_safety-06 | No |
| Gates low after reset until unlock + enable | regfile unlock + gate_safety enable | REQ-regfile-06, REQ-gate_safety-05 | No |
| Max-on watchdog on Q1 and Q3 | gate_safety, WDOG_MAX (locked register) | REQ-gate_safety-09 | No |
| Faults sticky until W1C, W1C ignored while the cause persists | gate_safety, protect | REQ-gate_safety-11, REQ-protect-04 | No |
| Any latched fault clears CTRL.enable; re-enable needs the key | regfile | REQ-regfile-12 | No |
| Async inputs through 2-FF synchronizers | sync2, spi_slave, spi_master, sar_if | REQ-*-01 of each | No |
| OVP / UVP / digital OCP | protect | REQ-protect-01 to 07 | **Source**: EXT_V / EXT_I only (adc_sel gone). **UVP arm**: CTRL.enable (was cv_cc.ss_done) |
| Boost duty cap about 0.75 | was mode_fsm (closed loop only) | none in silicon now | **Moved to firmware** |
| Setpoint <= OVP_LIM | was regfile VSET clamp | none in silicon now | **Moved to firmware**; OVP still trips |

**What a firmware bug can still do.**
- It can set any duty from 0 to 100 % on either leg. The interlock prevents simultaneous digital commands. Raw transitions between the continuous-drive endpoints can omit the programmed blanking.
- A 100 % boost duty holds Q3 on. With the current 271-clock limit, gate_safety trips fault_wdog on the 272nd consecutive high clock.
- OVP trips if Vout rises past OVP_LIM.

At startup the host programs and checks WDOG_MAX before enabling. The default readback of 0x0100 gives a 271-clock limit for the 250-clock carrier.

**What it cannot do.**
- Turn both switches of a leg on.
- Run past a latched fault.
- Re-enable without the unlock key.
- Change DEADTIME or WDOG_MAX while enabled without the key.

**OVP/OCP depend on the external ADC.** With the board ADC missing or stuck, protect sees no new
pairs and never trips. The pin OCP (ocp_n) and hw_kill_n still work. This was already true for OCP.
It is new for OVP, which used the SAR when CTRL.adc_sel was 0.

## SAR and external ADC interfaces

Both ADC paths are unchanged by the cut; what changed is who reads them. Firmware reads both
codes, and protect now uses only the external ADC.

**On-chip SAR** (sar_if, D-20261118-sar-handshake; Calvin's handoff 2026-11-18/19)

| Item | Value |
| --- | --- |
| Pins | sar_clk (CKS), sar_start (ENABLE), sar_ch, sar_done, sar_data[7:0], all met3 on the macro's x = 190 edge |
| Sample / convert | samples while sar_clk is high, converts while low; low phase 16 + 2 x ADC_CFG.sar_div clk, Calvin needs >= about 260 ns (13 clk) |
| Rate | one conversion per PWM period, starting 1 clk after sample_strobe (ADC_CFG.sample_point) |
| sar_start | level = ADC_CFG.ch_en[0]; held high, not pulsed |
| Capture | sar_done and sar_data through 2-FF syncs; data latched on synced DONE rise; 64-clk timeout |
| Code | raw is inverted two's complement; sar_if XORs with 0x7F, so SAR_V rises with voltage |
| Usable range | about 88 codes over 0.7 to 1.75 V at in_vout, about 6.4 bits |
| Known limit | ff / -40 C, 1.5 to 1.65 V: 3 to 11 codes off in 4 of 39 sims; the board divider keeps Vout at 0.7 to 1.45 V |
| sar_ch | constant 0 (Vout only) |

**External ADC** (spi_master, board part)

| Item | Value |
| --- | --- |
| Frame | 32 SCLK per PWM period, started by sample_strobe; word 1 = V, word 2 = I, 12 bits each |
| Outputs | EXT_V, EXT_I and one ext_valid strobe per frame |
| Users | protect (OVP, UVP on EXT_V; OCP on EXT_I); firmware via EXT_V / EXT_I |

**Which sensor closes the loop** is now a firmware choice (CTRL.adc_sel is gone). EXT_V has 12
bits; SAR_V has about 6.4 usable bits. The plan's "SAR is a Must" (D-20261026-scope-and-hdl) is
still met: the SAR is in silicon, readable, and on debug group 5.

## Verification status

The RTL passes every contract bench that exists for it: 9 of 9 sim points, 505 checks. But the
first harden in the digital region does not route: placed utilization is 73.9 %, and detailed
routing does not converge.

**Area, synthesis** (GHDL 7.0-dev + Yosys 0.70, sky130_fd_sc_hd tt, pre-placement)

| Block | Before 11-20 (um2) | After (um2) |
| --- | --- | --- |
| regfile | 12,234 | 6,078 |
| cv_cc | 6,739 | removed |
| mode_fsm | 4,442 | removed |
| dpwm | 4,362 | 4,362 |
| spi_slave | 2,935 | 2,935 |
| spi_master | 2,390 | 2,390 |
| gate_safety | 1,592 | 1,592 |
| sar_if | 1,431 | 1,431 |
| adc_sel | 1,150 | removed |
| protect | 865 | 865 |
| dbg_mux | 445 | 445 |
| **core_top, flattened** | **38,018 (697 FFs)** | **20,030 (431 FFs)** |

Without dither the core is 19,414 um2 (0.6k less); dither was kept.

**Harden experiment.** Setup:
- LibreLane 3.1 with the repo's `layout/digital/tt_um_cdbn_psu/config.yaml`;
- DIE_AREA set to the digital region (142 x 220 um) and PL_TARGET_DENSITY_PCT 60;
- no tile pin template, met4 max;
- scratch only, not committed.

| Metric | Value |
| --- | --- |
| Placed cells | 2,406 (402 flip-flops, 400 tap cells, 226 repair buffers) |
| Placed std-cell area | 21,334 um2 |
| Utilization | 73.9 % (floorplan effective 65.3 %) |
| Global route | 91 % of resources used, overflow 1,190: congested |
| Detailed route | 8,200 violations after 45 min; 3,972 after 14 optimization iterations (about 2.5 days), still not converged |

**Verdict:** it does not fit yet. A clean met1 to met4 route needs about 55 to 60 % here. That is
about 16 to 17k um2 placed, 4 to 5k um2 below today. Options are in Risks (R1).

**Simulation.** Run with xsim (Vivado 2025.1), locally, by the verifier agent on branch
`verif/resize-2x2` e614d91. The benches were written from the contracts only.

| Sim point | REQs covered | Checks | Result |
| --- | --- | --- | --- |
| rtl.core_top.contract | core_top-01 to 06, 08, 11 to 14 | 68 | PASS |
| rtl.regfile.contract | regfile-01 to 10, 12 | 53 | PASS |
| rtl.gate_safety.contract | gate_safety-01 to 12 | 79 | PASS |
| rtl.protect.contract | protect-01 to 07 | 61 | PASS |
| rtl.sar_if.contract | sar_if-01 to 09 | 113 | PASS |
| rtl.spi_master.contract | spi_master-01 to 06 | 46 | PASS |
| rtl.dbg_mux.contract | dbg_mux-01 to 03 | 7 | PASS |
| rtl.dpwm.contract | dpwm-01 to 09 | 55 | PASS |
| rtl.spi_slave.contract | spi_slave-01 to 09 | 23 | PASS |
| make quick | lint, regmap, runner selftest, decision log, model selftest | 5 points | PASS |

The core_top bench runs two DUT copies for the REQ-12 pin-for-pin compare. It also checks the dpwm
leg rule every period. A mutated bench whose duty is one clk long failed with 820 leg errors, so
the duty-path checker is sensitive.

**Not yet run:**
- REQ-core_top-15, the HIL firmware-in-the-loop test. It has no limits yet, and the runner has no draft form for a sim point.
- `make full` on the build server, which is the PR gate.
- A harden with the SAR macro placed.

**Verifier's contract questions** (answers tighten the benches):

1. regfile REQ-05: which edge is "the clk after the write"? The bench allows the falling edge after the write edge up to the next one.
2. regfile REQ-03: CTRL.dither_en is an RW field but not in the listed registers; the bench tests it with enable = 0.
3. core_top REQ-08: when is an SPI write "complete" (24th SCLK edge, wr_en or CS_N rise)? The bench allows up to 8 clk after the 24th edge and never puts a period start inside that window.
4. core_top REQ-01: RAW_IN latency is checked on debug groups 3 and 4 (measured 3 clk), since SPI cannot resolve one clk.
5. core_top REQ-13: the bench assumes sample_strobe and period_end share dpwm's latency.
6. REQ-04 "at the TT ports": the bench drives core_top. Add a tt_um_cdbn_psu wrapper bench?
7. core_top REQ-11: "the 2nd consecutive pair" is taken as ext cs_n rising after the 2nd over-limit frame; the trip came 2 clk later.
8. core_top REQ-12: MISO is not compared during the differing write frames (spi_slave leaves it undefined there). OK?
9. core_top REQ-03: "first clk after reset" is taken as the first rising edge with rst_n = 1.

## Risks, open questions and review checklist

The top risk is the fit itself. The 20.0k um2 number is before placement, and the harden config
does not yet reserve the SAR column.

| # | Risk | Impact | Mitigation / next step |
| --- | --- | --- | --- |
| R1 | Confirmed: the core does not route in 142 x 220 um (73.9 % placed, global route overflow, detailed route not converging). Needs 4 to 5k um2 less, or more room | Tapeout blocked | Round 3 options below, then re-harden with the SAR macro placed |
| R2 | No silicon boost-duty cap | A firmware bug can hold Q3 on until WDOG_MAX | Firmware clamps DUTY_BOOST; set WDOG_MAX near one period at start-up; or add a fixed silicon clamp (about 0.3k um2, Q9) |
| R3 | Loop bandwidth now set by the MCU | Slower transient response than the planned silicon loop | Model the PI at 10 to 50 kHz before setting REQ-core_top-15 limits (Q8) |
| R4 | OVP/UVP/OCP need the external ADC | No digital protection if the board ADC fails | Pin OCP and hw_kill_n remain; consider a firmware check that EXT_V updates |
| R5 | New regfile and core_top benches pass only locally | Unverified on the gate until make full runs | make full on the build server (PR gate) |
| R6 | (Corrected by Calvin, 2026-11-25.) The tt06 clock block at x 146 to 171 is needed: it makes the ADC's sampling clocks from sar_clk / sar_start, as agreed on 11-15. It is not an unused latch | None | Closed |
| R7 | Final streamout re-derives the SAR's urpm marker at 0.75 um | TT FEOL fail | Copy the macro GDS as-is, run KLayout FEOL on the top GDS (Calvin's note) |

**Round 3 options for R1** (estimates):

| Option | Change | Area effect |
| --- | --- | --- |
| a | Drop dither and its 8 register bits | about -0.9k um2 of cells |
| b | Drop dbg_mux and the debug groups, uio[7:1] tied 0 (a pin function change) | about -0.7k um2 |
| c | Contract-preserving rework of spi_slave and the regfile read mux | about -1 to -1.5k um2 |
| d | (Corrected by Calvin, 2026-11-25.) 184 x 204 um is not reachable: the reference cap runs out to x 188.8. Calvin took the top strip instead: the macro is now 190 x 211 um, and x 0 to 190, y 211 to 225.76 (about 2.8k um2) is digital | done; about +1.5k um2 of cells |
| e | Rotate the SAR (option D) | about +10k um2 of floor; a large layout redo |

Recommended: (a) + (c) + (d), then re-harden with the SAR macro placed.

**Open questions for you**

- Q8. Loop rate and tolerance: options and proposed limits in "HIL firmware loop rate" above; confirm K = 10 nominal, K = 20 corner and the limits.
- Q9. Decided 11-25: firmware clamp. Risk and required firmware/board guards in "Boost clamp in firmware" above.
- Q13. Decided 11-25: WDOG_MAX resets to 0x100 (271 clk), D-20261125-wdog-reset.
- Q10. Decided 11-25: yes ("all contracts approved"); dbg_mux joins them after round 3.
- Q11. Decided 11-25: approved. gate_safety, protect, sar_if and spi_master move to docs/contracts as they were. core_top and regfile changed again in round 3 (rev 11-25 deltas listed in each draft); they need a one-line OK before they move.
- Q12. Next harden: add the SAR macro (GDS + LEF from calvin/sar-front-end) and the x < 190 blockage to layout/digital/tt_um_cdbn_psu/config.yaml now?

**Review checklist**

- [ ] Scope: firmware loop and the moved functions are acceptable for the rev A demo
- [ ] Register map: 18 registers, kept addresses unchanged
- [ ] Gate safety: rule table above, no rule changed
- [ ] Protection on the external ADC only
- [ ] Area and harden result in Verification status
- [ ] Contract drafts core_top and regfile rev 11-20
- [ ] Plan deviation DEV-20261120-firmware-loop
- [ ] Answers to Q8 to Q12
