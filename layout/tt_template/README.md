# TT 2x2 analog template (third-party, pinned)

From [TinyTapeout/tt-support-tools](https://github.com/TinyTapeout/tt-support-tools) `tech/sky130A/def/analog/` at commit `02abf73b5f5dcd2eabdda92b074bf00c4446d886` (Apache-2.0, Tiny Tapeout LTD). Do not edit; re-fetch and bump the commit if TT updates the template.

| File | What it is |
|---|---|
| `tt_analog_2x2.def` | Tile outline (334.88 x 225.76 um) and pin positions; digital pins on met4 at the top edge, `ua[*]` on met4 at the bottom edge |
| `magic_init_project.tcl` | TT's Magic script: reads the DEF, draws met4 VDPWR/VGND stripes, writes GDS and `lef write -hide -pinonly` |
