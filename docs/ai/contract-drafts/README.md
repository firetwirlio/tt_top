# Contract drafts (agent-written, not approved)

Agents may not edit `docs/contracts/` (root CLAUDE.md). Drafts live here. To approve one, a
human reviews it, sets `status: approved`, `approved_by` and `approved_date`, and moves both
files to `docs/contracts/`. From then on the runner requires a sim point for every REQ in it.

| Block | Draft | Open questions |
|---|---|---|
| gate_safety | [gate_safety.md](gate_safety.md) | Q1 interlock on overlap, Q2 combinational OCP, Q3 watchdog vs held-on gates |
| spi_slave | [spi_slave.md](spi_slave.md) | Q1 R/W polarity, Q2 max SCLK |
| regfile | [regfile.md](regfile.md) | Q1-Q2 unlock rules, Q3 VSET clamp (#18) |
| dpwm | [dpwm.md](dpwm.md) | Q1 Q4 held on in buck mode, Q2 dead time at 100 % |
| protect | [protect.md](protect.md) | Q1 debounce N, Q2 depends on #18 |
