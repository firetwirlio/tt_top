# Contract: dbg_mux

> **Removed from silicon 2026-11-25 (D-20261125-area-cuts-round3).** uio[7:1] show fixed SAR/ADC timing signals instead (core_top.md, Debug pins); DBG_MUX is gone. The RTL is deleted from rtl/src on rtl/resize-2x2 and kept in history (branch rtl/sar-spim-adcsel-dbg).

Status: **draft** (agent, Opus 5.5, 2026-11-17). Needs Blake's approval.
Machine-readable copy: `dbg_mux.yaml`.
Sources: docs/architecture.md "Pin map" (uio[1..7] debug mux), regmap DBG_MUX.sel.

A registered 8-way mux of 7-bit debug groups onto uio[7:1]. core_top defines what each group contains (core_top.md "Debug groups").

## Interface
| Port | Dir | Width | Description |
|---|---|---|---|
| clk, rst_n | in | 1 each | |
| sel | in | 4 | DBG_MUX.sel |
| grp0 .. grp7 | in | 7 each | Debug groups; bit 0 goes to uio[1] |
| dbg | out | 7 | To uio[7:1], registered |

- Clock/reset: in reset, `dbg` = 0.
- Latency: 1 clk (registered, so no combinational glitches on the pins).
- Register fields used: DBG_MUX.sel.

## Requirements
| ID | Requirement | Limit |
|---|---|---|
| REQ-dbg_mux-01 | For sel = 1 .. 7, `dbg` equals `grp<sel>` delayed by exactly 1 clk. | 0 errors; 1 clk |
| REQ-dbg_mux-02 | For sel = 0 and sel = 8 .. 15, `dbg` = 0. `grp0` is not routed. | 0 violations |
| REQ-dbg_mux-03 | `dbg` = 0 during reset and in the first clk after it. | 0 violations |

## Out of scope
- Group contents (core_top). uio_oe (core_top).

## Open questions for the approver
- Q1. Proposed: sel = 0 (the reset value) outputs all zeros, so the debug pins are quiet by default, and grp0 is unused. The alternative is sel = 0 showing the gate group, which is handier at bring-up but toggles the pins from power-up.
