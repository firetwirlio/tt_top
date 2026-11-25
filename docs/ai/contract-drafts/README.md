# Contract drafts (agent-written, not approved)

Agents may not edit `docs/contracts/` (root CLAUDE.md). Drafts live here. To approve one, a
human reviews it, sets `status: approved`, `approved_by` and `approved_date`, and moves both
files to `docs/contracts/`. From then on the runner requires a sim point for every REQ in it.

| Block | Draft | State |
|---|---|---|
| core_top | [core_top.md](core_top.md) | rev 11-20 approved by Blake 2026-11-25; rev 11-25 deltas (D-20261125-area-cuts-round3: 8-bit thresholds REQ-16, fixed debug pins, removed list) need Blake's OK. REQ-15 (HIL firmware loop) has no limits yet (Q8): split it into its own draft when core_top moves |
| regfile | [regfile.md](regfile.md) | rev 11-20 approved by Blake 2026-11-25; rev 11-25 deltas (8-bit fields at 11:4, DBG_MUX removed) need Blake's OK |
| cv_cc | [cv_cc.md](cv_cc.md) | removed from silicon 2026-11-20 (D-20261120-area-cuts-round2) |
| mode_fsm | [mode_fsm.md](mode_fsm.md) | removed from silicon 2026-11-20 |
| adc_sel | [adc_sel.md](adc_sel.md) | removed from silicon 2026-11-20 |
| dbg_mux | [dbg_mux.md](dbg_mux.md) | removed from silicon 2026-11-25 (D-20261125-area-cuts-round3) |

Approved 2026-11-25 (Blake) and moved to docs/contracts/: gate_safety, protect, sar_if, spi_master.
