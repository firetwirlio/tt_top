# 2026-11-12 to 2026-11-15 SAR front-end layout and wrapper assembly

Given by: Calvin, in Claude Code, session https://claude.ai/code/session_013UhLqC15w4yXibjKrNwWpb

## Prompt
Continuing the SAR layout thread ("I want to keep working, what else can be done"), then
Calvin's decisions in the thread:
- 2026-11-12: "Yes, mux at bottom, ref above" (front-end placement in sar_adc_wrap).
- 2026-11-15: "we decided we should keep tt06-sar's own clock-generator block on top of the core"
  (with Blake), and "Follow Blake's doc: Vout on ua[0]" (docs/architecture.md pin assignment).

## Result (branch claude/project-thread-s7180k, based on calvin/sar-front-end)
- layout/scripts/build_sar_mux.tcl: draws sar_mux from analog/xschem/sar/sar_mux.sch.
- layout/scripts/place_sar_front_end.tcl: first front-end placement (superseded).
- layout/scripts/assemble_sar_adc_wrap.tcl + layout/mag/sar_wrap_route.mag: full assembly of
  sar_adc_wrap (front end, tt06-sar SUNSAR_CAPT8B_CV clock block, tt06's own core-to-clock-block
  and power wiring copied from the tt06-sar GDS, Apache-2.0, pins renamed to the
  docs/architecture.md SAR interface names).
- layout/lef/sar_adc_wrap.lef regenerated (lef write -pinonly).
Checks in the agent container: Magic DRC only the 30 known via3.5 flags inside the tt06 core;
extracted netlist shows every intended connection. Calvin runs the scripts on his machine.

## Follow-up (2026-11-15, afternoon)
Calvin: "what other work can I do" -> top-level check against the TT precheck rules found
metal5 in the sar_ref decap (cap_mim_m3_2). Calvin chose on a decision card: "Swap the
reference capacitor to the metal 3/4 type (cap_mim_m3_1)? -> Yes, same size and value".
Changes: layout/scripts/swap_sar_ref_cap.tcl (new), assemble_sar_adc_wrap.tcl (crossings over
the cap on metal2, drop column at x 139.45), sar_ref.sch symbol/model to cap_mim_m3_1,
regenerated LEF (pins unchanged). Verified: sar_ref DRC 0 + LVS match; sar_adc_wrap DRC 30
(known core via3.5 only), netlist unchanged, no metal5.

## Follow-up (2026-11-16): clock block beside the core (option, not yet adopted)
Calvin: "for this which option would need no input from blake?" / "I want to rework it, but I
dont want to fully commit to it yet since I will talk to blake later tonight".
Prepared, not applied to the main files: layout/scripts/narrow_sar_ref_cap.tcl (C1 -> W=14 L=30
x6, ~5 pF), layout/scripts/assemble_sar_adc_wrap_v2.tcl, layout/mag/sar_wrap_route2.mag,
layout/lef/sar_adc_wrap_v2.lef. Clock block transposed at x 146-170.8, y 83.3-199; top of the
block above y 208.7 is empty except the VPWR/VGND metal4 strips (x 154-157 / 160-163).
Verified in batch Magic: sar_ref DRC 0; sar_adc_wrap DRC 30 (known core via3.5 only); netgen:
v2 block matches the v1 block; no metal5. Sim (tt, mux + ref + ADC): 5.1 pF vs 10.9 pF codes
within +-1 (vref min 1.136 V vs 1.165 V); 7.4 pF at ss/125C and ff/-40C within +-2.

## 2026-11-17 evening: v2 made default, via3 enclosure fix
Prompt (Calvin): "ok I sent that to blake and awaiting his response. Now what do you recommend I do today?"
After D-20261117-sar-clock-block-v2 was accepted: assemble_sar_adc_wrap_v2.tcl became
assemble_sar_adc_wrap.tcl (v1 kept as assemble_sar_adc_wrap_v1.tcl), sar_adc_wrap_v2.lef became
sar_adc_wrap.lef (v1 kept as sar_adc_wrap_v1.lef). Running the TT precheck checks on the wrapper
GDS found 9 via3 cuts in the core failing KLayout via3.5 (met3 enclosure 0.09 on 2 adjacent
edges); tt06-sar's own top cell passes because its top level has met3 pads there. Added the
same pads (section 5 of the assemble script, and standalone fix_via3_enclosure.tcl).
Result: Magic DRC (precheck script) 0, KLayout BEOL/FEOL/offgrid 0, netlist matches v2.

## 2026-11-19 (Calvin)
> can you commit these notes to the repo
> can you put it into the github repo directly?

Context: SAR handoff notes and the draft analog sections for tt/docs/info.md, added under layout/docs/sar_adc_wrap/.

## 2026-11-22 (Calvin)
> Lets do option a

Context: option A = trim the SAR block outline to 190 x 209 um so the top strip goes to digital cells (round 3 of D-20261120-area-cuts-round2). Also fixes the double-size prBoundary in the GDS.

## 2026-11-25 (Calvin)
> can we do this Blake: add the SAR to his top config (the LEF and GDS from your branch) and run the layout with round 3.

Context: LibreLane is not available in the agent container, so this branch prepares the integration (netlist, config draft, top hookup script) for Blake to run. See layout/docs/sar_adc_wrap/integration-2026-11-25.md.
