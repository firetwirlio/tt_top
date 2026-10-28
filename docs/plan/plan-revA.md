# TTSKY26d Plan, rev A

Rev A, 2026-10-28. Supersedes the drafts of 10-17 to 10-26; history in claude/review-2026-10-26.md and the decisions log below.
Shuttle closes 2026-11-30. Internal submit target 2026-11-25. Built almost entirely by AI agents, so the schedule stays aggressive.

**Doc set (all rev A):** plan.md (this, the authority), option-b-architecture.md (RTL/pinout/regmap/SAR interface), option-b-power-system.md (HIL plant baseline + post-tapeout board), repo-structure.md, dev-process.md, bootstrap.md (Claude Code kickoff).

## Direction
- **Option B:** 4-switch buck-boost controller with on-chip SAR ADC feedback, CV/CC (constant voltage / constant current) bench PSU demo, std-cell PUF (physically unclonable function) if area allows.
- **Analog 2x2 template, no digital-template fallback.** The on-chip SAR is a Must.
- Parked: Option D (multiphase), Option A (sigma-delta), Option C (transceiver).

## Timing
- Chips expected ~2027-05-12, shipping ~2027-06-09. Only what ends up in the GDS is due 11-25.
- **FPGA HIL (hardware-in-the-loop) is pre-tapeout:** it proves the loop and ADC choices before they're frozen in silicon.
- Post-tapeout (Dec-May): real power board, PD input, firmware polish, SCPI, efficiency work, full AI orchestrator + dashboard.

## Scope

### In silicon (due 11-25)
| Block | Owner | Notes |
|---|---|---|
| SPI slave (R/W + 7-bit addr + 16-bit data, mode 0) | Blake | Shadow regs, write lock, W1C faults, ID + scratch |
| Register file (generated from regmap.yaml) | Blake | Fields only as wide as needed |
| 2x DPWM, programmable dead time, 4-bit dither | Blake | Dither replaces the delay line |
| Mode FSM: buck / buck-boost / boost with hysteresis | Blake | |
| CV + CC loops, min-select, anti-windup, soft-start | Blake | Bit-serial MAC (area); bumpless crossover; D term only if the model needs it |
| OCP/OVP/UVP fault latch, max-on-time watchdog | Blake | |
| Gate safety path | Blake | Gates forced low combinationally (no clock needed) by `hw_kill_n`, `ena=0`, `rst_n=0`, latched fault; HS/LS never both on |
| SPI master to external ADC + `adc_sel` | Blake | Both readings readable |
| SAR sequencer interface (2 channels per PWM period) | Blake | Matches Calvin's SAR interface (architecture doc) |
| Std-cell PUF | Blake | Area-budgeted; dropped at final harden if short |
| Debug mux | Blake | |
| SAR ADC, 2 single-ended channels (Vout, Iout) + analog mux | Calvin | Must |
| Core hardening (LibreLane) | Blake (proposed, confirm with Calvin) | |
| Top-level integration in analog template, DRC/LVS/PEX, final GDS | Calvin | |

### Cut from silicon (firmware or post-tapeout)
Delay line and adaptive dead time; PFM/burst, diode emulation, adaptive fsw, efficiency loop; third input-limit loop (firmware lowers ISET from the PD contract), constant power, energy counter; DIFF_STATS/auto-fallback; SPI burst/CRC/PMBus.

### Pre-tapeout verification: FPGA HIL
**Hardware:** AMD Spartan UltraScale+ SCU35 evaluation kit (SU35P: ~16K LUTs, ~33K flip-flops, 48 DSP slices), on USB to the build server. Programmed and debugged by agents through the AMD agent plugin + MCP server; `make hil` does the same through Vivado batch Tcl so it also runs unattended.

| Piece | What it is |
|---|---|
| Controller | The same VHDL core that gets taped out, clocked at 50 MHz like the TT target |
| Plant model | Fixed-point 4-switch buck-boost: L, C, ESR, load (R / current step), Vin, switch states, dead time. Baseline values in option-b-power-system.md |
| SAR model | Parameterized: bits (6-12), conversion latency, sample instant, offset/gain error, noise, input range |
| Ext ADC model | 12-bit SPI ADC, so the `adc_sel` path is tested |
| Host | UART (or JTAG-to-AXI) for stimulus + logging; Python scripts score each run against contract limits |

- Rough FPGA budget: controller ~1.5-3K LUTs, plant ~2-4K LUTs + ~10-20 DSP, ADC models + host ~1-2K LUTs. Fits the SU35P with room for a small ILA (integrated logic analyzer); keep ILAs small.

**HIL must answer (feeds 11-12 and 11-14):**
- Minimum SAR bits and maximum latency for stable CV and CC in all three modes, Vin 5-20 V
- Limit-cycle amplitude: DPWM count vs SAR LSB (least significant bit). At 200 kHz and 50 MHz one count is 80 mV at Vin=20 V vs a 58.6 mV 8-bit LSB, so dither is required; with 4-bit dither it's 5 mV
- Boost-mode stability: the right-half-plane zero (~13 kHz at 5->15 V, 0.9 A) sits near the LC resonance (~4.9 kHz), so CV crossover has to stay low (~2-3 kHz) in boost. Check gain scheduling per mode
- Fixed-point widths and gain ranges (seeded by the Python model); CV/CC crossover, soft-start overshoot, kill/fault response time

**Milestones:** Python model + first ADC numbers 11-01 -> plant + harness on SCU35 11-05 -> closed-loop CV 11-08 -> CV/CC + ADC sweep report 11-11 -> gates 11-12 / 11-14. HIL scenarios are sim points in `make full`.

## Proposed defaults to confirm at the 10-29 spec freeze
| Item | Default | Why |
|---|---|---|
| TT clock | 50 MHz (parameterized) | Verify TT max; DPWM/SPI ratios scale |
| fsw | 200 kHz | 250 counts/period (8 b) + 4-bit dither; ~250 clocks for the serial MAC |
| ua map | ua[0] = Vout sense, ua[1] = Iout sense, single-ended | |
| SAR | tt06-sar (8-bit) adapted to 2 single-ended channels | Calvin confirms vs JKU 12-bit |
| SAR rate | 2 conversions per PWM period (400 kS/s total) | tt06-sar runs to ~4 MS/s |
| Loop | PI per loop, 2 gain sets per mode | D term only if the model needs it |
| Regmap | v1 in option-b-architecture.md | |
| Reference model | Python | |

## SAR plan
- Start from tt06-sar (or JKU 12-bit), Calvin's call by 10-29. Two single-ended channels behind a mux is a front-end redesign; list the changes.
- tt06-sar silicon note: users report it needs inputs above ~0.6 V. The board front end must keep sense voltages in the SAR's valid range.
- **In-template fallback:** if the 2-channel front end isn't clean by 11-12, ship the proven single differential front end on Vout; CC closes on the external ADC.
- Interface spec (signals, timing, reference, range, settling, sample instant) is in the architecture doc; Calvin fills the TBDs by 10-29.

## Freeze dates
| Date | Gate |
|---|---|
| 10-29 | Spec freeze: defaults above confirmed, regmap v1, SAR source, interface spec, ownership |
| 11-01 | Dummy counter macro (VHDL -> Verilog netlist) hardened, placed in the 2x2 analog template, LVS clean, local precheck + TT Action green. First core area number. Python model first ADC numbers |
| 11-05 | HIL plant + harness running on SCU35 |
| 11-08 | Closed-loop CV on HIL |
| 11-11 | CV/CC + ADC sweep report |
| 11-12 | SAR checkpoint: schematic corners + first layout DRC/LVS clean, else single-channel differential front end |
| 11-14 | RTL feature freeze |
| 11-18 | Final harden (PUF dropped here if area is short); analog layout freeze |
| 11-21 | Top-level integration + full LVS clean; info.md draft |
| 11-23 | GDS freeze; precheck green |
| 11-25 | Submit. 11-26 to 11-30 buffer only |

**Single most important gate:** 11-01. With no fallback template, if the dummy macro isn't through precheck by then, everything else pauses until it is.

## HDL
- Core in VHDL, converted to a Verilog netlist (`ghdl --synth --out=verilog` or yosys-ghdl) for LibreLane. Proven at the 11-01 gate; if conversion fails, the ASIC core moves to Verilog that day.
- Testbenches: SystemVerilog (xsim on the build server). Gate-level sim: Icarus/Verilator in the container.

## Area (rough; real number at 11-01)
| Item | Cells | Placed area |
|---|---|---|
| Controller, lean (bit-serial MAC, ~16 regs x ~10 b) | ~1,200-2,000 | ~20k-58k um2 |
| PUF | ~280-490 | ~4k-11k um2 |
| tt06-sar 8-bit | n/a | filled a whole 1x2 |

| Tile | Free after SAR | Fits? |
|---|---|---|
| 1x2 (160 x 225 um) | ~0-7k um2 | No |
| 2x2 (334 x 225 um) | ~22k-39k um2 | Lean core only, tight (~53-63% optimistic; pessimistic doesn't fit) |

Rules: no parallel multipliers, narrow registers, PUF is the first cut.

## Chip
- 2x2 analog template, 2 analog pins, 1.8 V VDPWR.
- Cost: EUR 280 tiles + EUR 80 pins + EUR 600 (2 kits) + EUR 15 shipping = EUR 975, plus the SCU35 kit.

## Still open
- TT deliverables owners: info.yaml, docs/info.md (incl. SAR Apache-2.0 attribution), project.v stub. Draft by 11-20.
- Silicon bring-up plan draft (docs/bringup/plan.md) before tapeout so test hooks make it in.
- Post-tapeout: which MCU drives SPI/enable/PD; power board parts; budget.

## Decisions log
- 2026-10-17: SKY26d shuttle; 2 dev kits
- 2026-10-18: Option B main path; FPGA HIL plant model adopted; bench PSU CV/CC demo; SAR ch2 = output current
- 2026-10-26: Main repo private, tt/ public submodule; no AI secrets in GitHub, agents run locally; PR gate = full build on Blake's PC, no required approval
- 2026-10-26: Escalation ladder Haiku x4 -> Opus x3 -> Fable x3 (manual start) -> human, per task; build/PR failures start at Opus
- 2026-10-26: Contract-based verification: verifier and implementer agents work from the same contract in isolation; triage routes failures
- 2026-10-26: Scope cuts accepted except PUF (droppable at harden); SAR Must, no digital-template fallback; VHDL core -> Verilog netlist for LibreLane; FPGA HIL pre-tapeout; 1x2 ruled out on area, lean core required
- 2026-10-28: HIL on Spartan UltraScale+ SCU35 kit on the build server, agent-driven via the AMD plugin/MCP; aggressive schedule kept; plan set to rev A
