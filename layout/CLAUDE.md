# layout/ agent rules (stub; Calvin fills in)
Root CLAUDE.md applies. Calvin owns this directory, except digital/ (LibreLane config for core_top, Blake).

- Magic is the default layout tool; layout/.magicrc sources the PDK magicrc.
- DRC, extraction, LVS and GDS/LEF export run as batch Tcl in scripts/ (magic -dnull -noconsole). The GUI is for drawing only.
- LEF export uses `lef write ... -pinonly` (TT rule). GDS/LEF names must match the TT top_module.
- Commit only DRC/LVS/PEX summaries to reports/, not full logs.
- Layout geometry changes are Calvin's call: AI may triage DRC/LVS logs but not move geometry without approval.
