# Contract drafts (agent-written, not approved)

Agents may not edit `docs/contracts/` (root CLAUDE.md). Drafts live here. To approve one, a
human reviews it, sets `status: approved`, `approved_by` and `approved_date`, and moves both
files to `docs/contracts/`. From then on the runner requires a sim point for every REQ in it.

| Block | Draft | Open questions |
|---|---|---|
| gate_safety | [gate_safety.md](gate_safety.md) | answered 11-17; approve when its sim points land |
| regfile | [regfile.md](regfile.md) | answered 11-17; approve when its sim points land |
| protect | [protect.md](protect.md) | answered 11-17; approve when its sim points land |
| sar_if | [sar_if.md](sar_if.md) | rev 11-18 (D-20261118-sar-handshake): sar_clk pulse, sar_start level, CODE_XOR; 3 open (2 for Calvin: code mapping, DONE fall) |
| spi_master | [spi_master.md](spi_master.md) | 4 open (ext ADC part, channel map) |
| adc_sel | [adc_sel.md](adc_sel.md) | 2 open (defaults proposed) |
| cv_cc | [cv_cc.md](cv_cc.md) | rev 11-18 (D-20261118-area-cuts): CV-only, REQ-04 removed; 2 open (name, model CV-only mode) |
| mode_fsm | [mode_fsm.md](mode_fsm.md) | 4 open (boost Q1 100 % vs watchdog, MODE_HYST units need Blake) |
| dbg_mux | [dbg_mux.md](dbg_mux.md) | 1 open (default proposed) |
| core_top | [core_top.md](core_top.md) | rev 11-18: STATUS from block flags, removed registers, SAR pins; REQ-07/10 removed, REQ-11..13 new; 7 open |

## Revision 11-18
D-20261118-area-cuts and D-20261118-sar-handshake (both accepted) changed cv_cc, sar_if and core_top. Each draft lists its removed REQ IDs (`removed_requirements` in the yaml); surviving IDs keep their meaning or say what changed.
