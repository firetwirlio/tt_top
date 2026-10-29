# Contract: protect

Status: **draft** (agent, Opus 5.5, 2026-10-28). Needs Blake's approval.
Machine-readable copy: `protect.yaml`.
Sources: docs/plan/plan-revA.md (OCP/OVP/UVP fault latch, max-on-time watchdog); regmap OVP_LIM, UVP_LIM, OCP_LIM, STATUS. Watchdog and pin-level OCP live in gate_safety; this block covers the digital limits on ADC codes.

## Interface
| Port | Dir | Width | Description |
|---|---|---|---|
| clk, rst_n | in | 1 each | |
| adc_v, adc_i | in | 12 each | Loop ADC codes (ADC_V, ADC_I), 12-bit normalized |
| adc_valid | in | 1 | One-clk strobe when a new (adc_v, adc_i) pair is ready |
| ovp_lim, uvp_lim, ocp_lim | in | 12 each | Applied limits |
| uvp_arm | in | 1 | UVP active only after soft start (STATUS.ss_done) |
| clear_ovp, clear_uvp, clear_ocp_dig | in | 1 each | W1C strobes |
| fault_ovp, fault_uvp, fault_ocp_dig | out | 1 each | Sticky flags (fault_ocp_dig ORs into STATUS.fault_ocp with the pin OCP) |
| fault_out | out | 1 | OR of the three, to gate_safety `fault_in` |

## Requirements
| ID | Requirement | Limit |
|---|---|---|
| REQ-protect-01 | `adc_v > ovp_lim` on N consecutive valid samples sets `fault_ovp` (N = 2 proposed). | latched on sample N |
| REQ-protect-02 | `adc_i > ocp_lim` on N consecutive valid samples sets `fault_ocp_dig`. | latched on sample N |
| REQ-protect-03 | With `uvp_arm` = 1, `adc_v < uvp_lim` on N consecutive valid samples sets `fault_uvp`; with `uvp_arm` = 0 it never sets. | latched on sample N |
| REQ-protect-04 | Flags are sticky and clear only on their clear strobe while the condition is gone; a clear while the condition persists leaves the flag set. | 0 violations |
| REQ-protect-05 | `fault_out` = OR of the three flags, with no added latency. | 0 cycles |
| REQ-protect-06 | A single out-of-limit sample between in-limit samples sets no flag. | 0 false trips |
| REQ-protect-07 | Limits at their reset values (OVP/OCP 0xFFF, UVP 0) never trip. | 0 false trips |

## Out of scope
- Pin-level OCP, hw_kill and the max-on watchdog (gate_safety).
- Choosing limit values (firmware/board).

## Open questions for the approver
- Q1. Debounce N = 2 samples (one PWM period at 2 conversions/period)? A larger N is slower to trip, but the board's hardware OCP covers fast faults.
- Q2. Issue #18: with a 15 V sense full scale, OVP on a saturated code can't trip. The contract assumes the full scale is fixed per #18.
