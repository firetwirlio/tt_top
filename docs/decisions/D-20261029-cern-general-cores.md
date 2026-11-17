---
id: D-20261029-cern-general-cores
title: Pull CERN OHWR general-cores into ip/ as a pinned submodule for basic proven blocks
status: accepted
date: 2026-10-29
author: Claude (agent), at Blake's request
approver: Blake (2026-11-17)
scope: repo, rtl, ip
supersedes: []
---
## Context
Blake asked for CERN's proven open-source modules to be used for basic building blocks
(synchronizers, edge detect, glitch filter, reset, watchdog) instead of writing them fresh.
`ip/` is reserved for pinned third-party submodules (docs/repo-structure.md), but agents may
not edit `ip/`, so this needs a human decision.

## Decision (accepted by Blake, 2026-11-17)
Add https://gitlab.com/ohwr/project/general-cores as a submodule at `ip/general-cores`,
pinned to tag v2.3.0 (d1810d04b911096a31abbc7727b4b16b101951d7). rtl/src may instantiate
only an allow-list of files from `modules/common/`. Everything else in the repo is ignored.

Proposed allow-list (all VHDL, CERN-OHL-W-2.0+, no vendor primitives):
- `gc_sync_ffs`, `gc_sync`: 2-FF synchronizer with edge outputs (the async-input rule)
- `gc_edge_detect`, `gc_posedge`, `gc_negedge`
- `gc_glitch_filt`: debounce for hw_kill_n and other slow inputs
- `gc_extend_pulse`
- `gc_reset`, `gc_single_reset_gen`
- `gc_fsm_watchdog`
- `gencores_pkg` (pulled in by the above)

Excluded: `gc_dual_pi_controller` and `gc_moving_average`, because they use parallel `*`
multipliers (the lean-core rule). Also excluded: wishbone, FIFO, platform/ and anything with
vendor primitives.

## Alternatives
- Write these blocks ourselves in rtl/src. They're small, but a proven version lowers risk.
- Copy the files in instead of using a submodule. That loses the pin and makes upstream diffs hard.
- Use other libraries (open-logic, PoC). Equally good. general-cores was named and is
  CERN-maintained.

## Justification
The blocks are small, widely used in CERN/WR hardware, plain VHDL-93, and portable. `gc_sync`
uses only `keep`/`shreg_extract`/`rloc` attributes, which other tools ignore.

## Keep in mind
- License: CERN-OHL-W-2.0+ is weakly reciprocal. The public tt/ netlist must keep the notices,
  and any file we modify must stay under OHL-W. Don't modify; wrap instead.
- Check that GHDL/yosys (VHDL to Verilog netlist, D-20261026-scope-and-hdl) accepts
  `gencores_pkg`. It is large. If it fails, pin a trimmed package via a wrapper rather than
  editing upstream.
- Gate-safety logic (ena/rst_n/hw_kill_n/fault forcing Q1..Q4 low) stays in our own code.
  Library blocks only condition inputs.
- Contracts: tb treats these as part of the black-box DUT. The contract still specifies
  behavior (sync latency = 2 or 3 clocks, glitch-filter length) so the verifier doesn't need
  to read ip/.
- Area: check each instance against the 2x2 budget. `gc_glitch_filt` uses a counter width
  set by a generic, so keep it small.
- Needs `make setup` to `git submodule update --init ip/general-cores`. The build server
  must be able to reach gitlab.com, or we mirror the repo to GitHub.

## Licence and attribution (Blake, 2026-11-17)
- general-cores is CERN-OHL-W-2.0+ (Copyright CERN and contributors). We use it unmodified in
  an educational, non-commercial Tiny Tapeout project, and say so wherever it appears.
- `ip/README.md` lists each pinned submodule with its licence and version. The tt/ submission
  (`tt/docs/info.md` and the README) carries the same notice:
  "Uses CERN OHWR general-cores v2.3.0 (CERN-OHL-W-2.0+), unmodified, in an educational project."
- The licence itself applies as written; "educational" describes how we use the code, not a
  change of licence.
- Gitlab.com is reachable from the agent host (checked 2026-11-17: tag v2.3.0 resolves).

## Links
- https://gitlab.com/ohwr/project/general-cores
- docs/repo-structure.md (ip/)

## Superseded by
