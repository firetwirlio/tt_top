---
id: D-20261118-sar-macro-source
title: SAR block enters the top as GDS+LEF+netlist; the 49 tt06-sar cells it uses are copied into ip/tt06_sar/mag for rebuilding
status: proposed
date: 2026-11-18
author: Calvin
approver: Calvin, Blake
scope: layout, repo
supersedes: []
---
## Context
Blake's LibreLane flow builds the top cell and takes the SAR as a macro. The block
(sar_adc_wrap) uses cells from wulffern/tt06-sar (SUNSAR_SAR8B_CV core, SUNSAR_CAPT8B_CV
clock block and their children). Changing ip/ needs a human decision (CLAUDE.md), and
the open question has been how tt06-sar should enter the repo.

`gds write` from Magic puts every cell the block uses into one GDS. So the hardening flow
needs only `layout/gds/sar_adc_wrap.gds` and `layout/lef/sar_adc_wrap.lef`. It does not
need tt06-sar's source tree. The source is only needed to rebuild the block from the
Magic scripts.

## Decision (proposed)
1. The top flow uses `layout/gds/sar_adc_wrap.gds` + `layout/lef/sar_adc_wrap.lef` as the
   macro (MACROS in config.yaml), plus `layout/spice/sar_adc_wrap.spice` for full-chip LVS.
2. The 49 tt06-sar cells the block uses (SUNSAR_SAR8B_CV, SUNSAR_CAPT8B_CV and their
   children, ~130 KB of .mag text) are copied into `ip/tt06_sar/mag/`, with tt06-sar's
   LICENSE (Apache-2.0) and a README naming the source
   (https://github.com/wulffern/tt06-sar, commit b4ed33a6b0ac1925fa9e1671819e4d4cb6ef5eb0).
   layout/.magicrc already adds ip/*/mag, so no addpath lines are needed and anyone who
   clones tt_top can rebuild the block. Tested 2026-11-18: rebuild from only these 49 files
   gives DRC 0, KLayout via3.5 0, netlist identical.
3. `sar_adc_wrap.mag` must not carry absolute path hints on its `use` lines (Calvin's copy
   points at /foss/designs/tt06-sar/...); strip them before committing.
4. Any change to the block is a new GDS + LEF + netlist commit, rebuilt with
   `layout/scripts/assemble_sar_adc_wrap.tcl` and checked with the TT precheck decks.
   The GDS is the tapeout source of truth; the .mag files are kept in sync for rebuilding.
5. tt06-sar credit also goes in the tt/ docs (info.md), since the final GDS contains its cells.

## Downsides (accepted)
- Adds third-party files under ip/ (needs both owners' OK per CLAUDE.md).
- The copied cells are a snapshot; upstream tt06-sar fixes are not picked up (none expected).
- GDS is binary (~1.2 MB per version) and cannot be reviewed as a diff; the checks stand in.

## Alternatives
- **Same files under ip/sar_adc_wrap/ instead of layout/.** No submodule, same GDS + LEF +
  netlist + NOTICE, but kept with outside IP (the Magic rc already adds ip/*/mag). Fine if
  Blake prefers outside IP to live in ip/.
- **Git submodule of tt06-sar in ip/.** Fully reproducible, but tt06-sar has nested
  submodules over SSH URLs (the same problem that already hangs GitHub Desktop on tt/). It
  is large and adds setup steps on both machines a week before submit.
- **GDS + LEF only, tt06-sar pinned by URL/commit (no copied cells).** Fewer files, but the
  block can only be rebuilt by someone who clones tt06-sar separately and adds paths.

## Justification
Smallest change that makes both the top build and a rebuild of the block reproducible from
tt_top alone, with no submodule (tt06-sar's nested SSH submodules already hang GitHub
Desktop). The GDS is the tapeout artifact; the 49 cells keep it rebuildable. Neither
touches tt/.

## Keep in mind
- The tt/ submission repo will contain the final top GDS, which includes the tt06-sar
  cells. Apache-2.0 needs the license and attribution kept: add a NOTICE line in the
  tt/ docs (info.md credits).
- If the block changes after hardening, Blake re-runs the flow with the new GDS/LEF.

## Links
- D-20261117-sar-clock-block-v2
- calvin/drafts/sar-handoff-note-2026-11-18.md
