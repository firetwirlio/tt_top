# Contract: core_top (and the tt_um_cdbn_psu wrapper)

Status: **draft** (agent, Opus 5.5, 2026-11-17). Needs Blake's approval. It touches the pinout and gate pins, which are on the "ask a human" list. Nothing here changes them: it restates architecture.md.
Machine-readable copy: `core_top.yaml`.
Sources: docs/architecture.md "Block diagram", "Pin map", "Register map v1", "SAR interface"; D-20261028-tt-top-integration (`tt_um_cdbn_psu`, SAR as a placed macro); D-20261117-sar-vout-only; D-20261117-vset-clamp; DEV-20261117-drop-puf (proposed); every block contract and draft in docs/contracts/ and docs/ai/contract-drafts/.

`core_top` is the whole digital core: every block wired together, plus the input synchronizers. `tt_um_cdbn_psu` is the TT top cell. It passes the TT ports straight to `core_top` and connects the `sar_*` ports to the SAR macro (silicon) or to `sar_model` (HIL, selected by a generic). It has no logic of its own.

## Interface (TT ports of tt_um_cdbn_psu; core_top has the same names plus the sar_* ports)
| Port | Dir | Width | Description |
|---|---|---|---|
| clk | in | 1 | TT clock, 50 MHz default |
| rst_n | in | 1 | TT reset, active low |
| ena | in | 1 | TT enable |
| ui_in | in | 8 | Pin map below |
| uo_out | out | 8 | Pin map below |
| uio_in | in | 8 | Unused (all uio are outputs) |
| uio_out | out | 8 | Pin map below |
| uio_oe | out | 8 | Constant 0xFF |
| ua[0], ua[1] | analog | 2 | Vout and Iout sense to the SAR front end (tt_um only; core_top doesn't see them) |
| sar_start, sar_ch | out (core_top) | 1, 1 | To the SAR clock block ENABLE / mux (sar_ch = 0) |
| sar_done, sar_data | in (core_top) | 1, 8 | From the SAR, async |

### Pin map (exactly architecture.md)
| Pin | Signal | Source / sink |
|---|---|---|
| ui[0] | spi_sclk | spi_slave.sclk_raw |
| ui[1] | spi_cs_n | spi_slave.cs_n_raw |
| ui[2] | spi_mosi | spi_slave.mosi_raw |
| ui[3] | ext_adc_miso | spi_master.miso_raw |
| ui[4] | ocp_n | gate_safety.ocp_n_raw; RAW_IN.ocp_n |
| ui[5] | ext_cmp | RAW_IN.ext_cmp only |
| ui[6] | hw_kill_n | gate_safety.hw_kill_n_raw; RAW_IN.hw_kill_n |
| ui[7] | test_mode | RAW_IN.test_mode only (no function in rev A) |
| uo[0] | spi_miso | spi_slave.miso |
| uo[1] | Q1 buck HS | gate_safety.q[0] |
| uo[2] | Q2 buck LS | gate_safety.q[1] |
| uo[3] | Q3 boost LS | gate_safety.q[2] |
| uo[4] | Q4 boost HS | gate_safety.q[3] |
| uo[5] | ext_adc_sclk | spi_master.sclk |
| uo[6] | ext_adc_cs_n | spi_master.cs_n |
| uo[7] | fault_n | gate_safety.fault_n |
| uio[0] | ext_adc_mosi | spi_master.mosi |
| uio[7:1] | debug | dbg_mux.dbg[6:0] |

Every output bit is driven. There are no unused outputs to tie low, and uio_in is left unconnected inside (TT allows unused inputs).

## Wiring
| Signal | From | To |
|---|---|---|
| wr_en, rd_en, addr, wr_data / rd_data | spi_slave / regfile | regfile / spi_slave |
| period, d-shadow, dt_rise, dt_fall, dither_en, sample_point | regfile (applied) | dpwm (`d1`, `d2` come from mode_fsm, not from the regfile) |
| period_end | dpwm | regfile |
| sample_strobe | dpwm | sar_if, spi_master |
| sar_code, sar_valid | sar_if | adc_sel; SAR_V |
| ext_v, ext_i, ext_valid | spi_master | adc_sel; EXT_V, EXT_I |
| adc_v, adc_i, pair_valid | adc_sel | cv_cc, protect (`adc_valid` port = `pair_valid`); ADC_V, ADC_I |
| adc_valid | adc_sel | STATUS.adc_valid |
| vset | regfile (min(VSET, OVP_LIM)) | cv_cc |
| u, u_valid | cv_cc | mode_fsm |
| mode_cur | mode_fsm | cv_cc `mode`; STATUS.mode_cur |
| d1, d2 | mode_fsm | dpwm |
| duty_act | mode_fsm | DUTY_ACT |
| pwm_q | dpwm | gate_safety |
| enabled | regfile | gate_safety `enable` |
| fault_out | protect | gate_safety `fault_in` |
| uvp_arm | cv_cc `ss_done` | protect |
| run | `enabled and CTRL.loop_en and fault_n` | cv_cc, mode_fsm |
| STATUS.fault_ocp set | gate_safety.fault_ocp OR protect.fault_ocp_dig | regfile `status_set` |
| STATUS.fault_ovp / uvp / wdog / kill set | protect / protect / gate_safety / gate_safety | regfile `status_set` |
| STATUS clear strobes | regfile `clear_strobes` | fault_ocp clears both clear_ocp and clear_ocp_dig; the others clear their own flag |
| RAW_IN | 2-FF synchronized ui[5], ui[4], ui[6], ui[7] | regfile `ro_values` |
| PUF_CNT_A, PUF_CNT_B, PUF_RESP | constant 0 | regfile `ro_values` |
| SAR_I | constant 0 | regfile `ro_values` |

`status_set` is the flag level from each block (it re-sets the regfile bit every clk while the block's flag is set). So a W1C clear takes effect only after the cause is gone (REQ-regfile-08, REQ-gate_safety-11, REQ-protect-04).

### Debug groups (dbg_mux; bit 0 = uio[1])
| sel | Bits 0..6 |
|---|---|
| 0 | all 0 (reset) |
| 1 | Q1, Q2, Q3, Q4 (gate_safety.q, registered copy), period_end, sample_strobe, fault_n |
| 2 | sar_start, sar_valid, ext cs_n, ext_valid, pair_valid, u_valid, 0 |
| 3 | mode_cur[0], mode_cur[1], cc_active, ss_done, adc_valid, run, enabled |
| 4 | fault_ocp, fault_ovp, fault_uvp, fault_wdog, fault_kill, test_mode (sync), ext_cmp (sync) |
| 5 | u[12:6] |
| 6 | adc_v[11:5] |
| 7 | adc_i[11:5] |

- Clock/reset: in reset, uo_out = 0x60 (cs_n = 1, sclk = 1; Q1..Q4 = 0; fault_n = 0 per gate_safety), uio_out = 0x00 and uio_oe = 0xFF. In the first clk after reset with idle inputs (ui = 0x52: cs_n, ocp_n, hw_kill_n high), uo_out = 0xE0.
- Register fields used: all of regmap.yaml. PUF_CTRL and CTRL.puf_en are plain storage with no effect (DEV-20261117-drop-puf). ADC_CFG.sar_div and ch_en[1] are no-ops.

## Requirements
| ID | Requirement | Limit |
|---|---|---|
| REQ-core_top-01 | Every pin in the pin map reaches or comes from the listed block. Tested one function per pin through the TT ports: an SPI register read/write; the ext ADC frame with a model; ocp_n, hw_kill_n, ext_cmp and test_mode visible in RAW_IN within 3 clk; the gates; fault_n; and each debug group. | 0 errors |
| REQ-core_top-02 | `uio_oe` = 0xFF at all times, including during reset and with `ena` = 0. | 0 violations |
| REQ-core_top-03 | During reset, uo_out = 0x60 and uio_out = 0x00. With idle inputs, uo_out = 0xE0 in the first clk after reset. | 0 violations |
| REQ-core_top-04 | At the TT ports, uo[4:1] = 0 combinationally (no clock edges needed) whenever `ena` = 0, `rst_n` = 0, ui[6] = 0 or ui[4] = 0, for any internal state. uo[1]&uo[2] and uo[4]&uo[3] are never both 1. | 0 cycles; 0 violations |
| REQ-core_top-05 | A fault from either source sets its STATUS bit, drives fault_n low and holds Q1..Q4 low. Pin OCP and digital OCP both set STATUS.fault_ocp, and one W1C write clears both once their causes are gone. | 0 violations |
| REQ-core_top-06 | Read-only views: SAR_V = latest sar_code, SAR_I = 0, EXT_V/EXT_I = latest ext codes, ADC_V/ADC_I = adc_sel outputs, DUTY_ACT = mode_fsm.duty_act, PUF_CNT_A = PUF_CNT_B = PUF_RESP = 0. | 0 errors |
| REQ-core_top-07 | Writing any value to PUF_CTRL or CTRL.puf_en changes no output pin. Tested as a pin-for-pin compare against a run without those writes. | 0 differences |
| REQ-core_top-08 | Open loop end to end: after the unlock sequence, with CTRL.enable = 1 and loop_en = 0, uo[1..4] follow the dpwm leg rule for DUTY_BUCK/DUTY_BOOST/DEADTIME. Without the unlock, they stay 0. | +-0 clk |
| REQ-core_top-09 | Closed loop CV, with the HIL plant model, sar_model (8-bit) and ext ADC model, at the three hil/model OP_POINTS (buck 20->12 V, bb 12->12 V, boost 5->15 V; firmware gains, MODE_HYST 25/50, INT_LIMIT 3500): after soft start, mean Vout over 16 periods is within +-2 SAR LSB of VSET by 3600 periods after enable, and mode_cur equals the OP point's mode. | +-117 mV; <= 3600 periods |
| REQ-core_top-10 | Closed loop CC, same setup, with the load raised so Iout would exceed ISET: cc_active = 1 within 200 periods, and mean Iout over 16 periods stays <= ISET + 10 %. | <= 200 periods; +10 % |

## Out of scope
- Behaviour inside each block (its own contract).
- The SAR macro and its analog hookup to ua[0]/ua[1] (Calvin; D-20261109-floorplan-budget).
- PUF (DEV-20261117-drop-puf).
- Layout, harden config and tt/info.yaml.

## Open questions for the approver
- Q1. Proposed: `tt_um_cdbn_psu` has no logic and selects the SAR macro or sar_model with a generic, as architecture.md "FPGA HIL mapping" says. The SAR macro is instantiated as a black-box component in VHDL. Confirm that this survives the VHDL to Verilog conversion (the 11-01 flow converted only std-cell logic so far).
- Q2. Proposed: fault_n reads 0 during reset (gate_safety says all its outputs are low in reset), so uo[7] = 0 while rst_n = 0. Fine for the board?
- Q3. Proposed: test_mode (ui[7]) has no function in rev A and is only readable in RAW_IN. Any test hook to add before the freeze (bring-up plan)?
- Q4. Proposed: REQ-09 and REQ-10 limits (+-2 SAR LSB, 3600 periods, ISET + 10 %) come from the model's first numbers (limit cycle < 1 LSB, boost settles in about 3.4 ms, CC 2.07 A against 2.0 A). They are HIL sim points. Tighten or loosen?
