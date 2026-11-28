# sar_adc_wrap notes

Handoff notes for the SAR ADC block (sar_adc_wrap), kept with the layout.

- [handoff-2026-11-18.md](handoff-2026-11-18.md): pins, power, timing, codes and known limits, as sent to Blake with the v2 block.
- [handoff-update-2026-11-19.md](handoff-update-2026-11-19.md): new GDS (urpm fix), top-level streamout warning, netlist and ip/ files.
- [handoff-short-outline-2026-11-22.md](handoff-short-outline-2026-11-22.md): outline 190 x 211 um (drawn content to y 209, 2 um built-in halo), prBoundary fix, area check.
- [info-md-analog-draft.md](info-md-analog-draft.md): draft analog sections for tt/docs/info.md (how it works, how to test, external hardware, credits).

The block files themselves (GDS, netlist, rebuild cells) are on branch calvin/sar-front-end. See also issue #6 and decision D-20261118-sar-macro-source.

The reference for this handoff uses six SKY130 `cap_mim_m3_1` units, each 14 × 30 µm, in parallel. The first device terminal connects to `vref` and the second connects to `vss`. The layout generator records 856.72 fF per unit, or about 5.14 pF total. Both `analog/xschem/sar/sar_ref.sch` and `layout/spice/sar_adc_wrap.spice` describe this implementation. The divider consists of two `res_xhigh_po_0p35` devices with lengths 2.07 µm from VDD to the reference and 4.10 µm from the reference to ground, both with ground-connected bulk. Preserve the cold-corner qualification in the November 18 handoff when using the schematic for simulation.

### Check the reference devices

From the repo root with `PDK_ROOT` set to the installed PDK directory, run `python3 layout/scripts/check_reference.py`. It traces the schematic wires to the external pin symbols, places the actual PDK symbol pin boxes, and expands the extracted reference subcircuit to compare the model, port connections, dimensions and count of all eight devices. The source net calculation ignores cached wire-label attributes. To reproduce the negative control using the pre-correction drawing:

```sh
git show 190a938:analog/xschem/sar/sar_ref.sch > /tmp/sar_ref_before.sch
python3 layout/scripts/check_reference.py --schematic /tmp/sar_ref_before.sch
```

The corrected drawing reports six capacitors and two resistors. The old drawing exits nonzero and identifies the different capacitor model and width.

The comparison expands positive integral `m` counts through nested extracted instances and checks primitive `mf` or `mult` values. It counts the matching alias pair emitted by Xschem once. Unknown parameters, contradictory counts and nonintegral multiplicities need inspection. `python3 -m unittest discover -s layout/scripts -p test_check_reference.py` exercises grouping at both levels. Changing the shipped capacitor-bank instance to `m=2` must report 12 capacitors against the schematic's six.
