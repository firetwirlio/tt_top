---
id: D-20261028-tt-top-integration
title: Flat LibreLane top level on the TT 2x2 analog template DEF, met4-only PDN, SAR as a placed macro
status: proposed
date: 2026-10-28
author: agent (Claude Opus 5.5)
approver:
scope: layout/digital, layout, rtl/src/tt_um_*
supersedes: []
---
## Context
The 11-01 gate needs the hardened digital core inside the 2x2 analog template, LVS clean, through precheck. TT's analog spec forbids met5 (TT's power grid uses it) and requires power pins to be vertical met4 stripes, at least 1.2 um wide, spanning the tile from the bottom 10 um to the top 10 um. A digital macro hardened the usual way has met4 straps that a parent connects on met5, which isn't allowed here.

## Decision
Harden the TT top cell (`tt_um_*`) itself with LibreLane, using `FP_DEF_TEMPLATE` = TT's `tt_analog_2x2.def`. The digital core is std cells in that cell. The PDN is met4-only (`PDN_MULTILAYER: false`, no core ring), and its stripes are the VDPWR/VGND pins. The SAR comes in later as a placed macro (GDS/LEF from Calvin), with its analog nets routed to `ua[0..1]` by hand or by router as Calvin decides.

## Alternatives
- Harden the core as a separate macro, then integrate it in Magic with hand-drawn power stripes and signal routing (plan wording "placed in the 2x2 analog template"). More manual routing, and the macro's power straps need extending to tile height.
- A digital-template project with the SAR moved off-chip: ruled out (D-20261026-scope-and-hdl: SAR is a Must, no digital-template fallback).

## Justification
One flow produces the top GDS/LEF with DRC, LVS and STA. The template guarantees pin positions. Proven at the 11-01 gate with the dummy counter (results in issue #3).

## Keep in mind
- No met5 anywhere; RT_MAX_LAYER met4.
- The SAR region needs a placement blockage and an agreed power hookup (its own met4 stripes or a connection to VDPWR/VGND).
- Unused digital outputs must be driven (tie to GND), per TT.
- `top_module` name (placeholder `tt_um_cdbn_psu`) must match tt/info.yaml.

## Links
- docs/plan/plan-revA.md (Freeze dates: 11-01)
- https://www.tinytapeout.com/specs/analog/
- layout/digital/tt_um_cdbn_psu/config.yaml, layout/tt_template/

## Superseded by
