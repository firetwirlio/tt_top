# Contract: regfile

Status: **draft** (agent, Opus 5.5, 2026-10-28; revised 2026-11-20 for D-20261120-area-cuts-round2, firmware loop; rev 11-20 approved by Blake 2026-11-25; revised 2026-11-25 for D-20261125-area-cuts-round3). The 11-25 changes need Blake's OK.
Machine-readable copy: `regfile.yaml`.
Sources: rtl/regmap/regmap.yaml (fields, access, reset, shadow, locked), docs/architecture.md "SPI register interface", "Gate safety rules" 3 and 6.

Register storage and access rules for the 16-bit map. Generated constants in `work.regmap_pkg` define every address, field, reset value and mask; the RTL uses them, never literals.

## Interface
| Port | Dir | Width | Description |
|---|---|---|---|
| clk, rst_n | in | 1 each | Clock, reset (active low) |
| wr_en, rd_en, addr, wr_data | in | 1, 1, 7, 16 | From spi_slave |
| rd_data | out | 16 | Read data, valid 1 clk after `rd_en` |
| status_flags | in | 16 | Latched fault flags from their owners (gate_safety, protect), at the STATUS W1C bit positions. The regfile stores no copy. |
| `<reg>_<field>` (RO) | in | field width | One input per field of every RO register except ID and STATUS, `sar_v_code`, `ext_v_code`, `ext_i_code`, `raw_in_*` |
| `<reg>_<field>` (RW) | out | field width | One output per field of every RW register, equal to the written value (shadow registers included: dpwm captures them at each period start, REQ-dpwm-07). Examples: `pwm_period_period`, `duty_buck_integer`, `deadtime_rise` |
| enabled | out | 1 | CTRL.enable, accepted only after the unlock key |
| clear_strobes | out | 16 | One-clk strobe per STATUS bit written 1 |

Port naming (pinned 2026-11-17): `<reg>_<field>` is the regmap.yaml register name and field name, lower case, joined by `_`. The width comes from regmap.yaml. CTRL's fields follow the same rule (`ctrl_dither_en`), except that the enable bit is the `enabled` port.

## Requirements
| ID | Requirement | Limit |
|---|---|---|
| REQ-regfile-01 | After reset every register reads its regmap.yaml reset value. | all registers |
| REQ-regfile-02 | ID reads 0x2601 (regmap reset); writes to RO fields have no effect. | 0 changes |
| REQ-regfile-03 | Every RW field reads back any written value (OVP_LIM, UVP_LIM, OCP_LIM, ADC_CFG, PWM_PERIOD, DUTY_BUCK, DUTY_BOOST, CTRL.dither_en; DEADTIME and WDOG_MAX while not enabled). SCRATCH and DBG_MUX are gone. WDOG_MAX and the three limits keep only bits 11:4 (the field); bits 3:0 read 0 per REQ-04. | 0 errors over all single-bit and 100 random patterns per register |
| REQ-regfile-04 | Writes only change RW/WO field bits; bits outside any field read 0. | 0 violations |
| REQ-regfile-05 | A shadow register (PWM_PERIOD, DUTY_BUCK, DUTY_BOOST, DEADTIME) reads the written value at once, and its output port follows the written value on the clk after the write. The period-boundary apply is dpwm's capture at period start (REQ-dpwm-07), checked at core_top (REQ-core_top-08). | 0 errors |
| REQ-regfile-06 | Writing CTRL.enable = 1 sets `enabled` only if the previous write to LOCK was the unlock key (regmap `unlock_key`). Any other LOCK write, or any write to another register in between, cancels the unlock. | 0 violations |
| REQ-regfile-07 | A locked register (DEADTIME, WDOG_MAX) ignores writes while `enabled` = 1 unless the previous write was the unlock key. | 0 changes |
| REQ-regfile-08 | STATUS W1C bits read `status_flags` directly. A STATUS write with a W1C bit = 1 gives exactly one clk of `clear_strobes` on that bit, whether or not the flag is set; bits written 0 give none. | 0 violations |
| REQ-regfile-12 | Any W1C bit of `status_flags` = 1 clears `enabled` on the next clk. Setting it again needs the unlock key (REQ-06). A CTRL write with enable = 1 while already enabled keeps it enabled without the key. | 0 violations |
| REQ-regfile-09 | LOCK reads 0 (WO). | 0 violations |
| REQ-regfile-10 | Reads of unmapped addresses return 0 and writes to them change nothing. | 0 violations |

## Out of scope
- SPI framing (spi_slave). Fault detection (gate_safety, protect).
- What each field does downstream.

Removed on 11-20: REQ-regfile-11 (VSET clamp; VSET is gone, the setpoint lives in firmware). The other IDs keep their numbers.

## Answered questions (Blake, 2026-11-17 and 2026-11-18)
- 11-18 (D-20261118-area-cuts): STATUS fault bits come from `status_flags` (REQ-08); a latched fault clears `enabled` (REQ-12); the removed registers read 0 (REQ-10).
- Q1. Unlock = the previous SPI write was the key, no timeout (as proposed).
- Q2. Disabling (enable 1 -> 0) never needs the key (as proposed).
- Q3. REQ-11 stays: issue #18 is fixed by clamping VSET in RTL (D-20261117-vset-clamp).
- 11-20 (D-20261120-area-cuts-round2): firmware loop. SCRATCH, MODE_HYST, VSET, KP_V, KI_V, GAIN_BOOST, INT_LIMIT, SS_RATE, ADC_V, ADC_I, DUTY_ACT, CTRL.mode_force/loop_en/adc_sel and STATUS.mode_cur/ss_done/adc_valid removed; they read 0 (REQ-10). No applied copies in the regfile (REQ-05); STATUS has no RO bits, so `status_live` and `period_end` are gone.
- 11-25 (D-20261125-area-cuts-round3): DBG_MUX removed (0x30 reads 0); WDOG_MAX.max_on and OVP/UVP/OCP_LIM.code are 8-bit fields at bits 11:4, and their ports are 8 bits wide; ADC_CFG.ch_en is 1 bit.
