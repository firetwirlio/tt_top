# Contract: regfile

Status: **draft** (agent, Opus 5.5, 2026-10-28). Needs Blake's approval.
Machine-readable copy: `regfile.yaml`.
Sources: rtl/regmap/regmap.yaml (fields, access, reset, shadow, locked), docs/architecture.md "SPI register interface", "Gate safety rules" 3 and 6.

Register storage and access rules for the 16-bit map. Generated constants in `work.regmap_pkg` define every address, field, reset value and mask; the RTL uses them, never literals.

## Interface
| Port | Dir | Width | Description |
|---|---|---|---|
| clk, rst_n | in | 1 each | Clock, reset (active low) |
| wr_en, rd_en, addr, wr_data | in | 1, 1, 7, 16 | From spi_slave |
| rd_data | out | 16 | Read data, valid 1 clk after `rd_en` |
| period_end | in | 1 | One-clk strobe at the PWM period boundary (from dpwm) |
| status_set | in | 16 | Per-bit set strobes for STATUS W1C bits (fault sources) |
| status_live | in | 16 | Live values of STATUS RO bits |
| `<reg>_<field>` (RO) | in | field width | One input per field of every RO register except ID and STATUS, for example `adc_v_code`, `duty_act_integer`, `raw_in_ocp_n`, `puf_resp_resp` |
| `<reg>_<field>` (RW) | out | field width | One output per field of every RW register: the applied copy for shadow registers. `vset_code` is the clamped value min(VSET, OVP_LIM) (REQ-11). Examples: `pwm_period_period`, `duty_buck_integer`, `deadtime_rise` |
| enabled | out | 1 | CTRL.enable, accepted only after the unlock key |
| clear_strobes | out | 16 | One-clk strobe per STATUS bit written 1 |

Port naming (pinned 2026-11-17): `<reg>_<field>` is the regmap.yaml register name and field name, lower case, joined by `_`. The width comes from regmap.yaml. CTRL's applied fields follow the same rule (`ctrl_mode_force`, ...), except that the enable bit is the `enabled` port.

## Requirements
| ID | Requirement | Limit |
|---|---|---|
| REQ-regfile-01 | After reset every register reads its regmap.yaml reset value. | all registers |
| REQ-regfile-02 | ID reads 0x2601 (regmap reset); writes to RO fields have no effect. | 0 changes |
| REQ-regfile-03 | SCRATCH reads back any written value. | 0 errors over all 16 single-bit and 100 random patterns |
| REQ-regfile-04 | Writes only change RW/WO field bits; bits outside any field read 0. | 0 violations |
| REQ-regfile-05 | A shadow register (PWM_PERIOD, DUTY_BUCK, DUTY_BOOST, DEADTIME) reads the written value at once, and its applied copy (`reg_out`) changes only on the next `period_end`. | 0 early updates |
| REQ-regfile-06 | Writing CTRL.enable = 1 sets `enabled` only if the previous write to LOCK was the unlock key (regmap `unlock_key`). Any other LOCK write, or any write to another register in between, cancels the unlock. | 0 violations |
| REQ-regfile-07 | A locked register (DEADTIME, WDOG_MAX) ignores writes while `enabled` = 1 unless the previous write was the unlock key. | 0 changes |
| REQ-regfile-08 | STATUS W1C bits set on `status_set`, stay set, and clear only on a write with that bit = 1 (one `clear_strobes` pulse). `status_set` in the same clk as the clear wins (bit stays set). | 0 violations |
| REQ-regfile-09 | LOCK reads 0 (WO). | 0 violations |
| REQ-regfile-10 | Reads of unmapped addresses return 0 and writes to them change nothing. | 0 violations |
| REQ-regfile-11 | The applied VSET (`reg_out`) is min(VSET, OVP_LIM); the read-back value is what was written. Firmware must set OVP_LIM below the top ADC code (D-20261117-vset-clamp). | 0 violations |

## Out of scope
- SPI framing (spi_slave). Fault detection (gate_safety, protect).
- What each field does downstream.

## Answered questions (Blake, 2026-11-17)
- Q1. Unlock = the previous SPI write was the key, no timeout (as proposed).
- Q2. Disabling (enable 1 -> 0) never needs the key (as proposed).
- Q3. REQ-11 stays: issue #18 is fixed by clamping VSET in RTL (D-20261117-vset-clamp).
