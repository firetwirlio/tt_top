# Option B Architecture, rev A: Buck-Boost Controller + SAR ADC + PUF

Rev A, 2026-10-28. Replaces the 10-18 draft. plan.md is the authority on scope; this doc is the authority on interfaces. Items marked **TBD-1029** close at the 10-29 spec freeze.

## Goal
One VHDL core, one register map, one host script set, in two places:
1. **FPGA HIL (pre-tapeout):** SCU35 kit; the core drives a real-time plant model; SAR and external ADC are models.
2. **Silicon (summer 2027):** TT demo board + power board; the on-chip SAR replaces the SAR model.

## Block diagram
```
host --SPI--> [spi_slave] -> [regfile] -+-> [mode_fsm] -> [dpwm x2 + dead time + dither] -> [gate_safety] -> Q1..Q4
                                        |       ^                                              ^   ^
                                        +-> [cv_cc: 2x PI, serial MAC, min-select, soft-start] |   |
                                        |       ^                                              |   |
                                        |   [adc_sel] <- [sar_if] <- on-chip SAR (ua[0], ua[1])|   |
                                        |             <- [spi_master] <- external ADC          |   |
                                        +-> [protect: OCP/OVP/UVP latch, max-on watchdog] -----+   |
                                        +-> [puf]                                                  |
                                        +-> [dbg_mux] -> uio                                       |
hw_kill_n, ena, rst_n ----------------------------------------------------------------------------+
```
- One clock domain: TT clk (50 MHz default, parameterized). SPI slave is oversampled (SCLK <= clk/4).
- Every async input goes through a 2-FF synchronizer, except the kill path (below), which also acts combinationally.

## Gate safety rules (hard rules, each one a sim point)
1. Q1..Q4 = registered DPWM output AND `gate_allow`, where `gate_allow = ena AND rst_n AND hw_kill_n AND NOT fault_latched`. The AND is the last gate before the pin, so it works with no clock.
2. HS and LS of the same leg are never high together (Q1/Q2, Q4/Q3). Enforced in RTL and by an assertion.
3. After reset, gates stay low until CTRL.enable is set with the unlock sequence.
4. Max-on-time watchdog per gate: a gate held high longer than a set count latches a fault.
5. `ocp_n` low forces gates low combinationally and latches `fault_ocp` (synchronized).
6. Faults are sticky until cleared by W1C (write-1-to-clear) and hold gates off.

## SPI register interface
- Frame: 24 bit, mode 0. `[23]` R/W, `[22:16]` 7-bit address, `[15:0]` data. MSB first.
- Shadow registers (period, duties, dead time, limits) take effect at the PWM period boundary.
- Gate-timing registers ignore writes while enabled unless LOCK has the unlock key.

## Pin map
| Pin | Signal | Dir |
|---|---|---|
| ui[0] | spi_sclk | in |
| ui[1] | spi_cs_n | in |
| ui[2] | spi_mosi | in |
| ui[3] | ext_adc_miso | in |
| ui[4] | ocp_n (external fast comparator) | in |
| ui[5] | ext_cmp (raw, readable only) | in |
| ui[6] | hw_kill_n | in |
| ui[7] | test_mode | in |
| uo[0] | spi_miso | out |
| uo[1] | Q1 buck high-side | out |
| uo[2] | Q2 buck low-side | out |
| uo[3] | Q3 boost low-side | out |
| uo[4] | Q4 boost high-side | out |
| uo[5] | ext_adc_sclk | out |
| uo[6] | ext_adc_cs_n | out |
| uo[7] | fault_n | out |
| uio[0] | ext_adc_mosi | out |
| uio[1..7] | debug mux | out |
| ua[0] | Vout sense -> SAR ch0 | analog |
| ua[1] | Iout sense -> SAR ch1 | analog |

Unused outputs are tied low (TT rule). Board must assume these pins can toggle when another project is selected (see power doc safety).

## Register map v1 (proposed; frozen 10-29; source of truth = rtl/regmap/regmap.yaml)
Widths are targets; the Python model and HIL may adjust them before 11-14.

| Addr | Name | Access | Fields |
|---|---|---|---|
| 0x00 | ID | RO | chip/version |
| 0x01 | SCRATCH | RW | link test |
| 0x02 | CTRL | RW | enable, mode_force[1:0] (auto/buck/bb/boost), loop_en, adc_sel (sar/ext), dither_en, puf_en |
| 0x03 | STATUS | RO/W1C | fault_ocp, fault_ovp, fault_uvp, fault_wdog, fault_kill, mode_cur[1:0], cc_active, ss_done, adc_valid |
| 0x04 | LOCK | WO | unlock key |
| 0x08 | PWM_PERIOD | RW shadow | [9:0] clk counts |
| 0x09 | DUTY_BUCK | RW shadow | [13:0] = 10 b integer + 4 b dither (open loop) |
| 0x0A | DUTY_BOOST | RW shadow | [13:0] as above |
| 0x0B | DEADTIME | RW locked | rise[4:0], fall[4:0] in clk (20 ns steps) |
| 0x0C | MODE_HYST | RW | buck->bb [7:0], bb->boost [7:0] |
| 0x0D | WDOG_MAX | RW locked | max-on count |
| 0x10 | VSET | RW | CV target code |
| 0x11 | ISET | RW | CC limit code (firmware also lowers it for PD input limit) |
| 0x12-0x13 | KP_V, KI_V | RW | fixed point (format from Python model) |
| 0x14-0x15 | KP_I, KI_I | RW | fixed point |
| 0x16 | GAIN_BOOST | RW | gain set select / scale for boost mode (gain scheduling) |
| 0x17 | INT_LIMIT | RW | anti-windup clamp |
| 0x18 | SS_RATE | RW | soft-start step |
| 0x19-0x1B | OVP_LIM, UVP_LIM, OCP_LIM | RW | digital limits on ADC codes |
| 0x1C | ADC_CFG | RW | sample point in period, SAR clk div, ch enables |
| 0x1D | ADC_V | RO | Vout code closing the loop |
| 0x1E | ADC_I | RO | Iout code closing the loop |
| 0x1F | SAR_V, 0x20 SAR_I | RO | latest SAR codes |
| 0x21 | EXT_V, 0x22 EXT_I | RO | latest external ADC codes |
| 0x23 | DUTY_ACT | RO | applied duty |
| 0x24 | RAW_IN | RO | ext_cmp, ocp_n, hw_kill_n, test_mode (synchronized) |
| 0x28 | PUF_CTRL | RW | start, pair select, gate time |
| 0x29-0x2B | PUF_CNT_A, PUF_CNT_B, PUF_RESP | RO | |
| 0x30 | DBG_MUX | RW | debug select |

## SAR interface (Calvin owns the analog side; TBD-1029 items are his)
| Signal | Dir (core view) | Notes |
|---|---|---|
| sar_start | out | one-clk pulse from the DPWM sample strobe |
| sar_ch | out | 0 = Vout (ua[0]), 1 = Iout (ua[1]); held stable from start to done |
| sar_clk | out | divided from clk (ADC_CFG), or SAR self-timed: TBD-1029 |
| sar_done | in | conversion complete (synchronized if SAR is self-timed) |
| sar_data[7:0] | in | valid when done |

- Sequence per PWM period: strobe at ADC_CFG.sample_point -> ch0 -> ch1 back to back. Sample point placed away from switching edges.
- TBD-1029: whether tt06-sar's internal SAR state machine is kept (likely) or Blake's `sar_if` drives the bit cycling; reference source; valid input range (tt06-sar reportedly needs inputs > ~0.6 V); mux settling time; conversion time.

## Control loops
- CV and CC are PI loops sharing one bit-serial MAC; both compute every period; min-select picks the lower duty. The inactive integrator tracks to keep the crossover bumpless.
- Gain scheduling by mode (buck / buck-boost / boost): boost needs a much lower crossover because of its right-half-plane zero.
- Mode FSM moves on duty thresholds with hysteresis (MODE_HYST).

## FPGA HIL mapping
| Block | Silicon | HIL on SCU35 |
|---|---|---|
| Digital core | hardened macro | same VHDL |
| SAR | Calvin's macro | `sar_model` (bits, latency, error, noise) behind the same `sar_if` |
| External ADC | real part | `ext_adc_model` on the SPI master pins |
| Power stage | power board | `plant` fixed-point model |
| PUF ROs | std cells | stubbed counters (ROs aren't meaningful on FPGA) |
| Host | MCU on power board (TBD) | UART/JTAG host + Python |

Analog blocks sit behind wrappers with a generic that selects model vs real, so the core never changes between targets.
