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
