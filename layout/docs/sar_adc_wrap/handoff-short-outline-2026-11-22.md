# SAR block: shorter outline (2026-11-22)

Hi Blake, this is for round 3 in D-20261120-area-cuts-round2. I've cut the SAR block's outline down to what's actually drawn.

**What changed**
- The outline is now **190.00 x 209.00 um** (it was 190.00 x 225.76). The origin stays at the bottom-left, and the block stays at the left of the tile, x 0-190.
- The VPWR (met4 x 154-157) and VGND (met4 x 160-163) strips now run from y 5 to **209.0**. Please connect your PDN to them below y 209.
- Every signal pin is in the same place with the same layer and direction (sar_done is still the top one, y 207.60-208.60 on the x=190 edge).
- Nothing inside the block moved. The devices, the wiring and the urpm marker (1.27 um) are all unchanged, and so is the netlist (layout/spice/sar_adc_wrap.spice).

**Bug fix included:** the old GDS had its prBoundary marker (235/4) drawn at 380 x 451.5 um, twice the real size. That's an old Magic grid quirk; the LEF was always right. The new GDS has the marker at 190 x 209, so it no longer reaches past the tile in the top GDS.

**What you gain:** the strip x 0-190, y 209-225.76 (about 190 x 16.8 um, 3.2k um2 of silicon) is now yours. At 55-60 % density that's room for about 1.7-1.9k um2 of cells, which is less than the 3k in round 3. Your top-edge pins (ui/uo/uio, met4 at x 30.7-146.9) also route down through this strip, so some of it goes to those wires.

**Please keep a 2 um halo** between your cells and the SAR block. Without one, your flip-flops sit right above the comparator and the clock block, and switching noise can couple into the ADC. A 2 um halo costs only about 0.2k um2 of cells.

**Area check:** with the strip (about 1.7-1.9k), your dither cut (about 0.9k) and the SPI/read-mux rework (about 1-1.5k), the total is about 3.6-4.3k against the 4-5k in your round 2 note. That estimate came from a run with the full-height block, so could you re-run the harden with this LEF as soon as you can? If it's still short, the debug mux (about 0.4k) or a lower placement density looks like the next cut.

**Checks on the new GDS:** TT Magic DRC plus KLayout FEOL, BEOL and offgrid all give 0 errors, on my machine too. The trim was done in KLayout (layout/scripts/trim_sar_gds.py on branch claude/project-thread-s7180k), not Magic.

**Streamout reminder (same as before):** copy the SAR GDS as-is (Magic GDS readonly, or a KLayout merge). A Magic re-write brings the urpm 0.75 um error back.

**Files:** layout/gds/sar_adc_wrap.gds and layout/lef/sar_adc_wrap.lef on calvin/sar-front-end, commit 5238391. The new LEF differs from the old one only in SIZE and the two power RECTs.
