# analog/ agent rules (stub; Calvin fills in)
Root CLAUDE.md applies. Calvin owns this directory.

- xschem + ngspice, view-first (JKU style). Schematics in xschem/{sar,comparator,mux,top}/.
- Every testbench in sim/ has a .meas file with pass/fail limits; limits are human-owned.
- AI may run sims and triage results. Sizing and topology changes are Calvin's call: open a needs:decision issue.
- Tools come from the pinned container (env/). Start xschem with analog/xschemrc.
