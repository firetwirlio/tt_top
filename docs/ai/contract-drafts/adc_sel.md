# Contract: adc_sel

> **Removed from silicon 2026-11-20 (D-20261120-area-cuts-round2, firmware loop).** Not instantiated in core_top; the RTL is deleted from rtl/src on rtl/resize-2x2 and kept in history (branch rtl/sar-spim-adcsel-dbg) for rev B. protect now reads the external ADC pair directly.

Status: **draft** (agent, Opus 5.5, 2026-11-17). Needs Blake's approval.
Machine-readable copy: `adc_sel.yaml`.
Sources: D-20261117-sar-vout-only (ADC_I always from the external ADC; CTRL.adc_sel still picks the Vout source), regmap CTRL.adc_sel, ADC_V, ADC_I, STATUS.adc_valid (VSET/ISET/limits are "12-bit ADC codes, SAR left-aligned"); hil/model/psumodel/adc.py (codes left-aligned to 12 bits).

Picks the Vout code that closes the loop, normalizes it to 12 bits, pairs it with the external Iout code, and issues one strobe per fresh (V, I) pair to cv_cc and protect.

## Interface
| Port | Dir | Width | Description |
|---|---|---|---|
| clk, rst_n | in | 1 each | |
| adc_sel | in | 1 | CTRL.adc_sel: 0 = on-chip SAR, 1 = external ADC (Vout only) |
| sar_code, sar_valid | in | 8, 1 | From sar_if |
| ext_v, ext_i, ext_valid | in | 12, 12, 1 | From spi_master |
| adc_v | out | 12 | Loop Vout code (ADC_V), registered |
| adc_i | out | 12 | Loop Iout code (ADC_I), registered |
| pair_valid | out | 1 | One-clk strobe: a new (adc_v, adc_i) pair is on the outputs |
| adc_valid | out | 1 | STATUS.adc_valid level |

Normalization: `v_sel = sar_code & "0000"` (SAR left-aligned, `sar_code * 16`) when `adc_sel` = 0, and `ext_v` when `adc_sel` = 1. `i_sel = ext_i` always.

Freshness: `v_fresh` is set by `sar_valid` (adc_sel = 0) or `ext_valid` (adc_sel = 1). `i_fresh` is set by `ext_valid`. When both are set, the next clk loads `adc_v` <= `v_sel` and `adc_i` <= `i_sel`, pulses `pair_valid`, and clears both flags.

- Clock/reset: in reset, `adc_v` = `adc_i` = 0, `pair_valid` = 0 and `adc_valid` = 0, with both fresh flags clear.
- Latency: `pair_valid` comes 1 clk after the second of the two fresh events.
- Register fields used: CTRL.adc_sel, ADC_V.code, ADC_I.code, STATUS.adc_valid.

## Requirements
| ID | Requirement | Limit |
|---|---|---|
| REQ-adc_sel-01 | At each `pair_valid`, `adc_v` = `sar_code`*16 (adc_sel = 0) or `ext_v` (adc_sel = 1), using the latest captured values, and `adc_i` = `ext_i`. | 0 errors over 1000 random codes, both settings |
| REQ-adc_sel-02 | `pair_valid` pulses exactly once per fresh pair, 1 clk after both a V event and an I event have occurred since the last pair. Without a fresh V (for example a SAR timeout), no `pair_valid` is issued that period. | +-0 clk; 0 extra or missing pairs |
| REQ-adc_sel-03 | `adc_v` and `adc_i` change only on the `pair_valid` clk. | 0 violations |
| REQ-adc_sel-04 | `adc_valid` = 0 after reset and goes to 1 on the first `pair_valid`. A change of `adc_sel` clears `adc_valid` and both fresh flags in the next clk, so a pair never mixes events from before and after the change. | 0 violations |

## Out of scope
- Calibrating the gain and offset mismatch between SAR and ext ADC Vout codes (firmware sets VSET/OVP_LIM for the selected source).
- Fault checks on the codes (protect).
- SAR_V, EXT_V and EXT_I registers: they read `sar_code`, `ext_v` and `ext_i` directly (core_top).

## Open questions for the approver
- Q1. Proposed: when `adc_sel` = 0, SAR codes are scaled by 16 with zero low bits (like the model), not with the top bits repeated in the low bits. So the SAR top code is 4080, not 4095. Firmware must set OVP_LIM <= 4080 - margin, which fits D-20261117-vset-clamp.
- Q2. Proposed: adc_sel is meant to change only with the loop stopped. A change while running is safe (REQ-04: no pair until both sources are fresh again), but CV sees a step if the two sources disagree. No interlock is added.
