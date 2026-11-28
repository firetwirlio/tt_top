# Contract: core_top (and the tt_um_cdbn_psu wrapper)

Status: **draft** (agent, Opus 5.5, 2026-11-17; revised 2026-11-18 for D-20261118-area-cuts and D-20261118-sar-handshake). Needs Blake's approval. It touches the pinout and gate pins, which are on the "ask a human" list. Nothing here changes the TT pin map: it restates architecture.md. The SAR macro pins (`sar_clk`, `sar_start`) follow the accepted D-20261118-sar-handshake.
Machine-readable copy: `core_top.yaml`.
Sources: docs/architecture.md "Block diagram", "Pin map", "Register map v1", "SAR interface"; D-20261028-tt-top-integration (`tt_um_cdbn_psu`, SAR as a placed macro); D-20261118-area-cuts (CV-only silicon, STATUS from block flags, regmap trimmed); D-20261118-sar-handshake; D-20261117-vset-clamp; every block contract and draft in docs/contracts/ and docs/ai/contract-drafts/.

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
| ua[0], ua[1] | analog | 2 | Vout sense to the SAR front end; ua[1] (Iout) is not converted on chip (tt_um only; core_top doesn't see them) |
| sar_clk | out (core_top) | 1 | To the SAR CKS: sar_if.sar_clk (idle high, one T_LOW low pulse per period) |
| sar_start | out (core_top) | 1 | To the SAR ENABLE: sar_if.sar_start (level = ADC_CFG.ch_en[0] out of reset) |
| sar_ch | out (core_top) | 1 | To the SAR mux: constant 0 |
| sar_done, sar_data | in (core_top) | 1, 8 | From the SAR, async (to sar_if.sar_done_raw, sar_data_raw) |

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
Regfile ports use the pinned `<reg>_<field>` names (regfile.md "Port naming"), lower case, widths from regmap.yaml.

### Data path
| Signal | From | To |
|---|---|---|
| wr_en, rd_en, addr, wr_data / rd_data | spi_slave / regfile | regfile / spi_slave |
| pwm_period_period | regfile (applied) | dpwm `period`, mode_fsm `period` |
| deadtime_rise, deadtime_fall | regfile (applied) | dpwm `dt_rise`, `dt_fall` |
| ctrl_dither_en | regfile | dpwm `dither_en` |
| adc_cfg_sample_point | regfile | dpwm `sample_point` |
| duty_buck_integer & duty_buck_dither, duty_boost_integer & duty_boost_dither | regfile (applied) | mode_fsm `duty_buck`, `duty_boost` (14 bits, 10.4) |
| d1, d2 | mode_fsm | dpwm `d1`, `d2` |
| period_end | dpwm | regfile `period_end` |
| sample_strobe | dpwm | sar_if, spi_master |
| adc_cfg_ch_en(0), adc_cfg_sar_div | regfile | sar_if `ch_en0`, `sar_div`. adc_cfg_ch_en(1) is unconnected |
| sar_clk, sar_start, sar_ch | sar_if | core_top ports `sar_clk`, `sar_start`, `sar_ch` (SAR macro) |
| sar_done, sar_data | core_top ports | sar_if `sar_done_raw`, `sar_data_raw` |
| sar_code, sar_valid | sar_if (CODE_XOR = 0x7F, set at the core_top instance) | adc_sel; regfile `sar_v_code` |
| ext_v, ext_i, ext_valid | spi_master | adc_sel; regfile `ext_v_code`, `ext_i_code` |
| ctrl_adc_sel | regfile | adc_sel `adc_sel` |
| adc_v, adc_i, pair_valid | adc_sel | cv_cc (`adc_v`, `pair_valid` only), protect (`adc_v`, `adc_i`, `adc_valid` = `pair_valid`); regfile `adc_v_code`, `adc_i_code`. `adc_i` is always ext_i (the external ADC): it feeds protect's digital OCP and the ADC_I view, not the loop |
| vset_code (min(VSET, OVP_LIM)) | regfile | cv_cc `vset` |
| kp_v_gain, ki_v_gain, gain_boost_scale, int_limit_limit, ss_rate_step | regfile | cv_cc `kp_v`, `ki_v`, `gain_boost`, `int_limit`, `ss_rate` |
| u, u_valid | cv_cc | mode_fsm |
| ctrl_loop_en, ctrl_mode_force, mode_hyst_buck_bb, mode_hyst_bb_boost | regfile | mode_fsm `loop_en`, `mode_force`, `buck_bb`, `bb_boost` |
| mode_cur | mode_fsm | cv_cc `mode`; status_live[6:5] |
| duty_act | mode_fsm | regfile `duty_act_integer` = duty_act[13:4], `duty_act_dither` = duty_act[3:0] |
| ovp_lim_code, uvp_lim_code, ocp_lim_code | regfile | protect `ovp_lim`, `uvp_lim`, `ocp_lim` |
| wdog_max_max_on | regfile | gate_safety `wdog_max` |
| pwm_q | dpwm | gate_safety |
| enabled | regfile | gate_safety `enable` |
| fault_out | protect | gate_safety `fault_in` |
| uvp_arm | cv_cc `ss_done` | protect |
| run | `enabled and ctrl_loop_en and fault_n` | cv_cc, mode_fsm |
| dbg_mux_sel | regfile | dbg_mux `sel` |
| raw_in_ext_cmp, raw_in_ocp_n, raw_in_hw_kill_n, raw_in_test_mode | 2-FF synchronized ui[5], ui[4], ui[6], ui[7] | regfile |
| scratch_value | regfile | unconnected (read back only) |

### STATUS (regfile `status_flags`, `status_live`, `clear_strobes`)
The regfile stores no copy of the fault bits (D-20261118-area-cuts decision 3, REQ-regfile-08). `status_flags` carries the owning blocks' latched flag levels:

| Bit | status_flags | clear_strobes drives |
|---|---|---|
| 0 fault_ocp | gate_safety.fault_ocp OR protect.fault_ocp_dig | both gate_safety `clear_ocp` and protect `clear_ocp_dig` |
| 1 fault_ovp | protect.fault_ovp | protect `clear_ovp` |
| 2 fault_uvp | protect.fault_uvp | protect `clear_uvp` |
| 3 fault_wdog | gate_safety.fault_wdog | gate_safety `clear_wdog` |
| 4 fault_kill | gate_safety.fault_kill | gate_safety `clear_kill` |
| 15..5 | 0 | unconnected |

`status_live`: bits 6:5 = mode_fsm.mode_cur, bit 8 = cv_cc.ss_done, bit 9 = adc_sel.adc_valid, all other bits 0. There is no `cc_active` (bit 7 reads 0).

A W1C write clears a flag only once its cause is gone (REQ-gate_safety-11, REQ-protect-04), and STATUS reads the flag directly, so a W1C of a flag whose cause persists still reads 1. Any latched fault clears `enabled` (REQ-regfile-12).

Removed registers (D-20261118-area-cuts): ISET, KP_I, KI_I, SAR_I, PUF_CTRL, PUF_CNT_A, PUF_CNT_B, PUF_RESP, CTRL.puf_en, STATUS.cc_active. The regfile has no ports for them, and their addresses read 0 (REQ-regfile-10). core_top has no PUF and no SAR_I tie-offs.

### Debug groups (dbg_mux; bit 0 = uio[1])
| sel | Bits 0..6 |
|---|---|
| 0 | all 0 (reset) |
| 1 | Q1, Q2, Q3, Q4 (gate_safety.q, registered copy), period_end, sample_strobe, fault_n |
| 2 | sar_clk, sar_valid, ext cs_n, ext_valid, pair_valid, u_valid, sar_start |
| 3 | mode_cur[0], mode_cur[1], 0 (was cc_active), ss_done, adc_valid, run, enabled |
| 4 | fault_ocp, fault_ovp, fault_uvp, fault_wdog, fault_kill, test_mode (sync), ext_cmp (sync) |
| 5 | u[12:6] |
| 6 | adc_v[11:5] |
| 7 | adc_i[11:5] |

Group 2 bit 0 shows `sar_clk` instead of `sar_start`, since `sar_start` is now a level; `sar_start` moves to the previously unused bit 6 (Q5).

- Clock/reset: in reset, uo_out = 0x60 (cs_n = 1, sclk = 1; Q1..Q4 = 0; fault_n = 0 per gate_safety), uio_out = 0x00, uio_oe = 0xFF, sar_clk = 1, sar_start = 0, sar_ch = 0. In the first clk after reset with idle inputs (ui = 0x52: cs_n, ocp_n, hw_kill_n high), uo_out = 0xE0.
- Register fields used: all of regmap.yaml. ADC_CFG.ch_en[1] is a no-op.

## Requirements
| ID | Requirement | Limit |
|---|---|---|
| REQ-core_top-01 | Every pin in the pin map reaches or comes from the listed block. Tested one function per pin through the TT ports: an SPI register read/write; the ext ADC frame with a model; ocp_n, hw_kill_n, ext_cmp and test_mode visible in RAW_IN within 3 clk; the gates; fault_n; and each debug group. | 0 errors |
| REQ-core_top-02 | `uio_oe` = 0xFF at all times, including during reset and with `ena` = 0. | 0 violations |
| REQ-core_top-03 | During reset, uo_out = 0x60 and uio_out = 0x00. With idle inputs, uo_out = 0xE0 in the first clk after reset. | 0 violations |
| REQ-core_top-04 | At the TT ports, uo[4:1] = 0 combinationally (no clock edges needed) whenever `ena` = 0, `rst_n` = 0, ui[6] = 0 or ui[4] = 0, for any internal state. uo[1]&uo[2] and uo[4]&uo[3] are never both 1. | 0 cycles; 0 violations |
| REQ-core_top-05 | A fault from either source sets its STATUS bit, drives fault_n low, holds Q1..Q4 low and clears CTRL.enable. Pin OCP and digital OCP both show in STATUS.fault_ocp, and one W1C write of bit 0 clears both once their causes are gone; while either cause persists, STATUS.fault_ocp still reads 1 after the write. | 0 violations |
| REQ-core_top-06 | Read-only views: SAR_V = latest sar_code (raw SAR data XOR 0x7F), EXT_V/EXT_I = latest ext codes, ADC_V/ADC_I = adc_sel outputs, DUTY_ACT = mode_fsm.duty_act, STATUS.mode_cur/ss_done/adc_valid = the block levels, STATUS bit 7 = 0. | 0 errors |
| REQ-core_top-08 | Open loop end to end: after the unlock sequence, with CTRL.enable = 1 and loop_en = 0, uo[1..4] follow the dpwm leg rule for DUTY_BUCK/DUTY_BOOST/DEADTIME. Without the unlock, they stay 0. | +-0 clk |
| REQ-core_top-09 | Closed loop CV, with the HIL plant model, sar_model (8-bit, driven by `sar_clk`/`sar_start`) and ext ADC model, at the three hil/model OP_POINTS (buck 20->12 V, bb 12->12 V, boost 5->15 V; firmware gains, MODE_HYST 25/50, INT_LIMIT 3500): after soft start, mean Vout over 16 periods is within +-2 SAR LSB of VSET by 3600 periods after enable, and mode_cur equals the OP point's mode. | +-117 mV; <= 3600 periods |
| REQ-core_top-11 | Digital OCP on ADC_I. Closed loop CV as in REQ-09 (buck OP point), with OCP_LIM set below the load current the ext ADC model reports: protect trips on ADC_I (from the external ADC, whatever CTRL.adc_sel is), STATUS.fault_ocp = 1, fault_n = 0 and Q1..Q4 = 0 within 3 periods of the 2nd consecutive over-limit pair, and CTRL.enable reads 0. Tested with CTRL.adc_sel = 0 and 1. | <= 3 periods; 0 violations |
| REQ-core_top-12 | Removed registers. Writes of random values to 0x11, 0x14, 0x15, 0x20 and 0x28..0x2B, and to CTRL bit 6 (was puf_en), read back 0 at those addresses (bit 6 of CTRL reads 0) and change no output pin. Tested as a pin-for-pin compare against the same run without those writes. | 0 differences |
| REQ-core_top-13 | SAR pins. With ADC_CFG.ch_en[0] = 1, `sar_start` = 1; `sar_clk` goes low once per PWM period, 1 clk after the sample strobe at ADC_CFG.sample_point, for 16 + 2*ADC_CFG.sar_div clk (tested at sar_div 0 and 15); `sar_ch` = 0. With ch_en[0] = 0, `sar_start` = 0 and `sar_clk` stays 1. | +-0 clk; 0 violations |

Removed on 11-18: REQ-core_top-07 (PUF_CTRL/puf_en writes change no pin; the registers are gone, replaced by REQ-12) and REQ-core_top-10 (closed-loop CC; CC is in firmware, replaced by REQ-11). The other IDs keep their numbers.

## Out of scope
- Behaviour inside each block (its own contract).
- Constant current (firmware reads ADC_I/EXT_I and lowers VSET, D-20261118-area-cuts).
- The SAR macro and its analog hookup to ua[0] (Calvin; D-20261109-floorplan-budget).
- Layout, harden config and tt/info.yaml.

## Open questions for the approver
- Q1. Proposed: `tt_um_cdbn_psu` has no logic and selects the SAR macro or sar_model with a generic, as architecture.md "FPGA HIL mapping" says. The SAR macro is instantiated as a black-box component in VHDL. Confirm that this survives the VHDL to Verilog conversion (the 11-01 flow converted only std-cell logic so far).
- Q2. Proposed: fault_n reads 0 during reset (gate_safety says all its outputs are low in reset), so uo[7] = 0 while rst_n = 0. Fine for the board?
- Q3. Proposed: test_mode (ui[7]) has no function in rev A and is only readable in RAW_IN. Any test hook to add before the freeze (bring-up plan)?
- Q4. Proposed: REQ-09 limits (+-2 SAR LSB, 3600 periods) come from the model's first numbers (limit cycle < 1 LSB, boost settles in about 3.4 ms). REQ-11's 3 periods is 2 pairs (protect N = 2) plus pipeline. They are HIL sim points. Tighten or loosen?
- Q5 (new, 11-18). Debug group 2 now shows `sar_clk` on bit 0 and `sar_start` on bit 6 (bit 6 was 0). Group 3 bit 2 (cc_active) reads 0. OK, or put something else in group 3 bit 2?
- Q6 (new, 11-18). docs/architecture.md "SAR interface" still describes the old one-clk `sar_start` pulse and a TBD `sar_clk`. It should be updated to D-20261118-sar-handshake; not done in this PR (contract drafts only).
- Q7 (new, 11-18). sar_model (HIL) must follow the new handshake (sample while `sar_clk` high, convert while low, DONE rising with data, code = inverted two's complement) for REQ-09 to run. Is that on the hil side's list?
