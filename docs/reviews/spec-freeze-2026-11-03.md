# Spec freeze checklist, 2026-11-03

The 10-29 spec freeze (plan-revA "Freeze dates") has not closed. This lists what still has to be decided before the spec is locked, grouped by who decides it. Items in part A block Calvin's layout start; part B blocks contract approval and the core RTL.

The work behind these numbers is in PRs #20, #21, #23, #26, #27 and branch `rtl/dpwm-spi`.

## A. Analog and top level (Calvin, with Blake)

| # | Decide | Default on the table | Why it blocks | Ref |
|---|---|---|---|---|
| A1 | SAR source | tt06-sar 8-bit, adapted to 2 single-ended channels behind a mux (JKU 12-bit is the alternative) | Macro footprint, the whole SAR interface | #6, plan "SAR plan" |
| A2 | SAR timing: self-timed, or `sar_clk` from the core (ADC_CFG divider); does tt06-sar keep its own bit-cycling FSM | Self-timed, internal FSM kept; `sar_done` goes through a 2-FF synchronizer | `sar_if` contract (due 11-08) | architecture.md "SAR interface" TBD-1029 |
| A3 | SAR reference source, valid input range (tt06-sar reportedly needs > ~0.6 V), mux settling time, conversion time | Need 2 conversions inside one 5 us PWM period (200 kHz), with the sample point away from switching edges | Board sense front end, sample point in ADC_CFG | architecture.md TBD-1029 |
| A4 | Vout sense full scale | Raise from 15 V to 16.5-18 V (64-70 mV LSB at 8 bits) | At 15 V the loop winds up to 18.1 V with VSET = 15 V and OVP can't see it. Sets the divider and the SAR input range | #18 |
| A5 | Fallback trigger | If the 2-channel front end isn't DRC/LVS clean by 11-12, ship the single differential front end on Vout; CC closes on the external ADC | Layout plan for the mux | plan "SAR plan" |
| A6 | Top-level integration | Flat LibreLane top cell on the 2x2 analog template DEF, met4-only PDN, SAR placed as a macro inside it. TT forbids met5 in analog projects | Floorplan, power straps, who runs the top-level flow | D-20261028-tt-top-integration (proposed, PR #21) |
| A7 | Floorplan split of the 2x2 (334 x 225 um) | Reserve the core region from the area numbers below; SAR macro and its pins next to ua[0], ua[1] | Calvin's placement | plan "Area" |
| A8 | Core hardening owner | Blake (proposed in plan-revA; confirm with Calvin) | Who owns the core macro/flat run | plan "Scope" |
| A9 | ua map | ua[0] = Vout sense, ua[1] = Iout sense, single-ended; 2 paid analog pins | Analog pin cost and routing | plan defaults, architecture.md "Pin map" |
| A10 | tt/ repo public; info.yaml tiles 2x2 and real top_module (`tt_um_cdbn_psu` placeholder) | | TT's GitHub Action is the authority for the 11-01 gate; agents can't edit tt/ | #17 |

**Area so far** (sky130_fd_sc_hd, tt corner, yosys + ghdl, std-cell area before placement):

| Block | Cell area | FFs | Note |
|---|---|---|---|
| dpwm | 4,200 um2 | 63 | contract-complete |
| spi_slave | 3,015 um2 | 74 | ~30 FFs can be shared with the shift register later |
| dummy counter (11-01 gate) | 2,621 um2 | | flow proof only |

The plan's estimate for the lean core is still 20k-58k um2 placed against ~22k-39k um2 free after the SAR. The skeleton core number (#5) follows once regfile, cv_cc and mode_fsm exist.

## B. Digital spec (Blake)

| # | Decide | Proposed | Ref |
|---|---|---|---|
| B1 | Regmap v1 | As in rtl/regmap/regmap.yaml: unlock key 0xA5C3, ID 0x2601, dither_en resets to 1, widths per the model (KP/KI 8-bit with >>8 / >>12 shifts, u 13 bits) | regmap.yaml `tbd` notes, PR #20 |
| B2 | TT clock and fsw | 50 MHz, 200 kHz (250 counts/period + 4-bit dither) | plan defaults |
| B3 | SPI R/W polarity, max SCLK | bit 23 = 1 is a read; SCLK <= clk/4, tested at clk/4 and clk/5 | spi_slave Q1-Q2 |
| B4 | MISO after CS_N rises | The 2-FF rule means MISO clears ~2-3 clk after CS_N rises, not at once. Accept, or allow raw CS_N to gate MISO only | spi_slave REQ-01 vs REQ-07 (found by the implementer) |
| B5 | Unlock rules | Previous SPI write must be the key, no timeout; disabling never needs the key | regfile Q1-Q2 |
| B6 | VSET clamp to OVP_LIM in RTL | Yes, alongside A4 | regfile Q3, #18 |
| B7 | Gate watchdog scope | One counter per gate; only Q1 and Q3 (switching devices) are watched, Q2/Q4 exempt because they are held on by design in buck/boost | gate_safety Q3, dpwm Q1 |
| B8 | HS+LS both requested | Force both low (and flag it as a DPWM bug) | gate_safety Q1 |
| B9 | OCP pin gating | Combinational on ocp_n plus latch | gate_safety Q2 |
| B10 | Dead time at 100 % boundary | Rule applies every period (costs dt_rise only at 100 %) | dpwm Q2 |
| B11 | Protect debounce | N = 2 samples (one PWM period) | protect Q1 |
| B12 | Line transients | Firmware drops VSET / disables around a USB-PD contract change; no silicon cost | #19 |
| B13 | HIL plant error bounds | 50 mA + 2 %, 50 mV + 0.5 % (below one 8-bit LSB); diode-at-zero DCM model is enough | hil_plant open questions, PR #23 |
| B14 | Sim point limits (human-owned) | hil.plant.contract min_checks 26, fpga.uart.bridge 10, hil.harness.sim 25 | PRs #23, #26, #27 |
| B15 | CERN general-cores under ip/ | Accept with the allow-list, pin v2.3.0, license check for the public netlist | #24, PR #25 |

Once B3-B11 are answered, the five contract drafts can move from docs/ai/contract-drafts/ to docs/contracts/ (human-only), which turns their sim points into gate checks.
