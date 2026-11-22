# sar_adc_wrap notes

Handoff notes for the SAR ADC block (sar_adc_wrap), kept with the layout.

- [handoff-2026-11-18.md](handoff-2026-11-18.md): pins, power, timing, codes and known limits, as sent to Blake with the v2 block.
- [handoff-update-2026-11-19.md](handoff-update-2026-11-19.md): new GDS (urpm fix), top-level streamout warning, netlist and ip/ files.
- [handoff-short-outline-2026-11-22.md](handoff-short-outline-2026-11-22.md): outline trimmed to 190 x 209 um, prBoundary fix, 2 um halo request, area check (commit 5238391 on calvin/sar-front-end).
- [info-md-analog-draft.md](info-md-analog-draft.md): draft analog sections for tt/docs/info.md (how it works, how to test, external hardware, credits).

The block files themselves (GDS, netlist, rebuild cells) are on branch calvin/sar-front-end. See also issue #6 and decision D-20261118-sar-macro-source.
