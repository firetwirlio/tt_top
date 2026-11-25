# Contract: core_top (and the tt_um_cdbn_psu wrapper)

Status: **draft** (agent, Opus 5.5, 2026-11-17; revised 2026-11-18 for D-20261118-area-cuts and D-20261118-sar-handshake; revised 2026-11-20 for D-20261120-area-cuts-round2, firmware loop; rev 11-20 approved by Blake 2026-11-25; revised 2026-11-25 for D-20261125-area-cuts-round3: 8-bit limit and watchdog fields, fixed debug pins, REQ-16). The 11-25 changes need Blake's OK. It touches the pinout and gate pins, which are on the "ask a human" list. Nothing here changes the TT pin map: it restates architecture.md. The SAR macro pins (`sar_clk`, `sar_start`) follow the accepted D-20261118-sar-handshake.
Machine-readable copy: `core_top.yaml`.
Sources: docs/architecture.md "Block diagram", "Pin map", "SAR interface"; D-20261028-tt-top-integration; D-20261118-area-cuts; D-20261118-sar-handshake; D-20261120-area-cuts-round2; every block contract and draft in docs/contracts/ and docs/ai/contract-drafts/.

`core_top` is the whole digital core: every block wired together, plus the input synchronizers. `tt_um_cdbn_psu` is the TT top cell. It passes the TT ports straight to `core_top` and connects the `sar_*` ports to the SAR macro (silicon) or to `sar_model` (HIL, selected by a generic). It has no logic of its own.

**Firmware loop (11-20).** There is no control loop in silicon. Firmware reads SAR_V, EXT_V and EXT_I over SPI and writes DUTY_BUCK and DUTY_BOOST, which go straight to dpwm `d1` / `d2`. dpwm captures them, PWM_PERIOD and DEADTIME at each period start (REQ-dpwm-07). cv_cc, mode_fsm and adc_sel are not in the design. Silicon keeps the safety path: gate_safety, protect (OVP, UVP, digital OCP on the external ADC) and the pin OCP.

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
| sar_start | out (core_top) | 1 | To the SAR ENABLE: sar_if.sar_start (level = ADC_CFG.ch_en out of reset) |
| sar_ch | out (core_top) | 1 | To the SAR mux: constant 0 |
| sar_done, sar_data | in (core_top) | 1, 8 | From the SAR, async (to sar_if.sar_done_raw, sar_data_raw) |

### Pin map (exactly architecture.md, unchanged)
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
| uio[7:1] | debug | fixed debug bits (Debug pins below) |

Every output bit is driven. uio_in is left unconnected inside (TT allows unused inputs).

## Wiring
Regfile ports use the pinned `<reg>_<field>` names (regfile.md "Port naming"), lower case, widths from regmap.yaml.

| Signal | From | To |
|---|---|---|
| wr_en, rd_en, addr, wr_data / rd_data | spi_slave / regfile | regfile / spi_slave |
| pwm_period_period | regfile | dpwm `period` |
| deadtime_rise, deadtime_fall | regfile | dpwm `dt_rise`, `dt_fall` |
| ctrl_dither_en | regfile | dpwm `dither_en` |
| adc_cfg_sample_point | regfile | dpwm `sample_point` |
| duty_buck_integer & duty_buck_dither | regfile | dpwm `d1` (14 bits, 10.4) |
| duty_boost_integer & duty_boost_dither | regfile | dpwm `d2` (14 bits, 10.4) |
| sample_strobe | dpwm | sar_if, spi_master |
| adc_cfg_ch_en (1 bit since 11-25), adc_cfg_sar_div | regfile | sar_if `ch_en0`, `sar_div` |
| sar_clk, sar_start, sar_ch | sar_if | core_top ports (SAR macro) |
| sar_done, sar_data | core_top ports | sar_if `sar_done_raw`, `sar_data_raw` |
| sar_code | sar_if (CODE_XOR = 0x7F at the instance) | regfile `sar_v_code` |
| ext_v, ext_i, ext_valid | spi_master | protect `adc_v`, `adc_i`, `adc_valid`; regfile `ext_v_code`, `ext_i_code` |
| ovp_lim_code, uvp_lim_code, ocp_lim_code (8 bits = code[11:4]) | regfile | protect `ovp_lim` = ovp & 1111, `uvp_lim` = uvp & 0000, `ocp_lim` = ocp & 1111 (12 bits) |
| enabled | regfile | gate_safety `enable`; protect `uvp_arm` |
| wdog_max_max_on (8 bits = max_on[11:4]) | regfile | gate_safety `wdog_max` = max_on & 1111 (12 bits) |
| pwm_q | dpwm | gate_safety |
| fault_out | protect | gate_safety `fault_in` |
| raw_in_ext_cmp, raw_in_ocp_n, raw_in_hw_kill_n, raw_in_test_mode | 2-FF synchronized ui[5], ui[4], ui[6], ui[7] | regfile |

`period_end` from dpwm goes only to the debug pins (the regfile no longer takes it).

### STATUS (regfile `status_flags`, `clear_strobes`)
| Bit | status_flags | clear_strobes drives |
|---|---|---|
| 0 fault_ocp | gate_safety.fault_ocp OR protect.fault_ocp_dig | both gate_safety `clear_ocp` and protect `clear_ocp_dig` |
| 1 fault_ovp | protect.fault_ovp | protect `clear_ovp` |
| 2 fault_uvp | protect.fault_uvp | protect `clear_uvp` |
| 3 fault_wdog | gate_safety.fault_wdog | gate_safety `clear_wdog` |
| 4 fault_kill | gate_safety.fault_kill | gate_safety `clear_kill` |
| 15..5 | 0 | unconnected |

STATUS has no RO bits. A W1C clears a flag only once its cause is gone (REQ-gate_safety-11, REQ-protect-04). Any latched fault clears `enabled` (REQ-regfile-12).

UVP is armed while `enabled` = 1 (was cv_cc.ss_done). UVP_LIM resets to 0, which never trips (REQ-protect-07); firmware raises it after its own soft start.

### Debug pins (fixed since 11-25; dbg_mux and DBG_MUX removed)
| Pin | Signal |
|---|---|
| uio[1] | sar_clk (sar_if) |
| uio[2] | sar_done, raw from the SAR macro (observation only, no logic) |
| uio[3] | sar_valid (sar_if) |
| uio[4] | sample_strobe (dpwm) |
| uio[5] | period_end (dpwm) |
| uio[6] | ext_valid (spi_master) |
| uio[7] | enabled (CTRL.enable as applied) |

- Clock/reset: in reset, uo_out = 0x60 (cs_n = 1, sclk = 1; Q1..Q4 = 0; fault_n = 0 per gate_safety), uio_out = 0x02 when sar_done = 0 (uio[1] = sar_clk = 1), uio_oe = 0xFF, sar_clk = 1, sar_start = 0, sar_ch = 0. In the first clk after reset with idle inputs (ui = 0x52), uo_out = 0xE0.
- Register fields used: all of regmap.yaml.

## Requirements
| ID | Requirement | Limit |
|---|---|---|
| REQ-core_top-01 | Every pin in the pin map reaches or comes from the listed block. Tested one function per pin through the TT ports: an SPI register read/write; the ext ADC frame with a model; ocp_n, hw_kill_n, ext_cmp and test_mode visible in RAW_IN within 3 clk; the gates; fault_n; and each debug pin. | 0 errors |
| REQ-core_top-02 | `uio_oe` = 0xFF at all times, including during reset and with `ena` = 0. | 0 violations |
| REQ-core_top-03 | During reset, uo_out = 0x60 and uio_out = 0x02 (sar_clk idles high on uio[1]; sar_done = 0). With idle inputs, uo_out = 0xE0 in the first clk after reset. | 0 violations |
| REQ-core_top-04 | At the TT ports, uo[4:1] = 0 combinationally (no clock edges needed) whenever `ena` = 0, `rst_n` = 0, ui[6] = 0 or ui[4] = 0, for any internal state. uo[1]&uo[2] and uo[4]&uo[3] are never both 1. | 0 cycles; 0 violations |
| REQ-core_top-05 | A fault from either source sets its STATUS bit, drives fault_n low, holds Q1..Q4 low and clears CTRL.enable. Pin OCP and digital OCP both show in STATUS.fault_ocp, and one W1C write of bit 0 clears both once their causes are gone; while either cause persists, STATUS.fault_ocp still reads 1 after the write. | 0 violations |
| REQ-core_top-06 | Read-only views: SAR_V = latest sar_code (raw SAR data XOR 0x7F), EXT_V/EXT_I = latest ext codes, STATUS bits 15..5 = 0. | 0 errors |
| REQ-core_top-08 | Duty path end to end: after the unlock sequence, with CTRL.enable = 1, uo[1..4] follow the dpwm leg rule for DUTY_BUCK/DUTY_BOOST/DEADTIME/PWM_PERIOD. A write to any of them takes effect at the first period start after the SPI write completes, never inside a period. Without the unlock, uo[1..4] stay 0. | +-0 clk; 0 partial periods |
| REQ-core_top-11 | Digital OCP on EXT_I. With the duty path running (REQ-08) and the ext ADC model reporting a current above OCP_LIM: STATUS.fault_ocp = 1, fault_n = 0 and Q1..Q4 = 0 within 3 periods of the 2nd consecutive over-limit pair, and CTRL.enable reads 0. Same for OVP on EXT_V above OVP_LIM. | <= 3 periods; 0 violations |
| REQ-core_top-12 | Removed registers. Writes of random values to 0x01, 0x0C, 0x10 to 0x18, 0x1D, 0x1E, 0x20, 0x23 and 0x28 to 0x2B, and to 0x30, and to CTRL bits 1 to 4 and 6 to 15, ADC_CFG bit 15 and bits 3:0 of WDOG_MAX, OVP_LIM, UVP_LIM and OCP_LIM, read back 0 at those addresses / bits and change no output pin. Tested as a pin-for-pin compare against the same run without those writes. | 0 differences |
| REQ-core_top-13 | SAR pins. With ADC_CFG.ch_en = 1, `sar_start` = 1; `sar_clk` goes low once per PWM period, 1 clk after the sample strobe at ADC_CFG.sample_point, for 16 + 2*ADC_CFG.sar_div clk (tested at sar_div 0 and 15); `sar_ch` = 0. With ch_en = 0, `sar_start` = 0 and `sar_clk` stays 1. | +-0 clk; 0 violations |
| REQ-core_top-14 | UVP arming. With CTRL.enable = 0, EXT_V below UVP_LIM sets no fault_uvp. With CTRL.enable = 1, it sets fault_uvp after 2 consecutive pairs (REQ-protect-03). At UVP_LIM = 0 (reset) it never sets. | 0 violations |
| REQ-core_top-16 | 8-bit thresholds (D-20261125-area-cuts-round3). OVP trips above OVP_LIM[11:4]*16 + 15 and OCP above OCP_LIM[11:4]*16 + 15 (EXT codes); UVP trips below UVP_LIM[11:4]*16; the watchdog trips when Q1 or Q3 has been high for more than WDOG_MAX[11:4]*16 + 15 clk. At reset (OVP_LIM 0xFF0, UVP_LIM 0x000, OCP_LIM 0xFF0) OVP, UVP and OCP never trip; WDOG_MAX resets to 0x100, a 271 clk limit (D-20261125-wdog-reset). Tested at each limit +-1 code / clk. | +-0 code; +-0 clk |
| REQ-core_top-15 | Firmware-in-the-loop CV (HIL): the HIL plant, sar_model and ext ADC model, with a host loop that reads EXT_V (or SAR_V) once per K PWM periods over SPI and writes DUTY_BUCK / DUTY_BOOST using hil/model's controller. At the three OP points (buck 20->12 V, bb 12->12 V, boost 5->15 V) the mean Vout over 16 periods is within the limit of VSET after settling. | limits from a model run at the firmware loop rate (open question Q8) |

Removed: REQ-core_top-07 (11-18, PUF), REQ-core_top-09 (11-20, silicon closed-loop CV; replaced by REQ-15), REQ-core_top-10 (11-18, closed-loop CC). The other IDs keep their numbers.

## Out of scope
- Behaviour inside each block (its own contract).
- The control law, soft start, mode choice (buck / buck-boost / boost), CV and CC: all firmware.
- The SAR macro and its analog hookup to ua[0] (Calvin; D-20261109-floorplan-budget).
- Layout, harden config and tt/info.yaml.

## Open questions for the approver
- Q1 to Q7: as on 11-18 (Q5's group 2/3 layout is replaced by the table above).
- Q8 (new, 11-20). REQ-15's limits and loop rate K need a model run of hil/model's controller at a firmware rate (for example one update per 4 to 20 PWM periods). Until then REQ-15 is a draft sim point with no limit.
- Q9 (new, 11-20). Firmware must clamp DUTY_BOOST (the 0.75 boost cap was in mode_fsm). Silicon still stops a stuck gate with WDOG_MAX and OVP. Is the firmware clamp enough, or keep a fixed silicon clamp (about 0.3k um2)?
