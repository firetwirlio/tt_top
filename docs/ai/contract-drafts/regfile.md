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
| ro_values | in | per register | Values of RO registers (ADC_V, SAR_V, ..., RAW_IN, PUF_*) |
| reg_out | out | per register | Applied values of RW registers (shadow registers: the applied copy) |
| enabled | out | 1 | CTRL.enable, accepted only after the unlock key |
| clear_strobes | out | 16 | One-clk strobe per STATUS bit written 1 |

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
| REQ-regfile-11 | VSET is clamped to <= OVP_LIM when applied (see issue #18). | pending decision |

## Out of scope
- SPI framing (spi_slave). Fault detection (gate_safety, protect).
- What each field does downstream.

## Open questions for the approver
- Q1. REQ-06 unlock: "previous write was the key" (proposed) vs a key plus timeout? Proposed: previous SPI write, no timeout.
- Q2. Does disabling (enable 1 -> 0) need the key? Proposed: no; disabling is always allowed.
- Q3. REQ-11 depends on issue #18 (sense full scale). Drop it if the decision is to only rescale the sense divider.
