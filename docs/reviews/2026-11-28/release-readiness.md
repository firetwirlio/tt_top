# Release readiness, 2026-11-28 (shuttle closes Mon 2026-11-30)

**Verdict: the silicon candidate passes TT's precheck and every signoff check except slow-corner
slew. It is not yet releasable.** Two things block it: the audit's open P0s (PR #46, see below)
and a few human-only submission steps. If #46 is merged, its RTL change needs one more harden
before export.

## Candidate

| Item | Value |
| --- | --- |
| Branch / commit | `rtl/resize-2x2` 5779197 (RTL + benches + approvals; harden config 82cf292) |
| SAR macro | calvin/sar-front-end 3b3e9d4, 190 x 211 um, placed at (0.46, 2.72) |
| Artifacts (not in git) | `/home/bn/tiny_tapeout/tt_top_release_candidate_2026-11-28/`: GDS, LEF, netlists, info.yaml, project.v, metrics, precheck report |
| GDS sha256 | 4f8ae983c1909e6e9b25aee1bfe3cc7fdf5182ca35f697b3588a6c53475771cb |
| LEF sha256 | 0d60bdce8fdcc7ff8af4f3f01602e500587fbe0ba591bbc6796bb76d5b2100fc |

## Gates

| Gate | Result | Owner |
| --- | --- | --- |
| TT precheck (pinned tt-support-tools 02abf73) | **PASS**: Magic DRC, KLayout FEOL/BEOL/offgrid, pin, boundary, power pin, layer, cell name, urpm/nwell, analog pin, Verilog | done |
| LibreLane route DRC / Magic DRC / KLayout DRC | 0 / 0 / 0 | done |
| LVS (incl. SAR power + signals, ua[0]/ua[1]) | 0 errors | done |
| Antenna | 0 | done |
| Setup / hold, all 9 corners | met: WS +5.19 ns / +0.11 ns | done |
| Max slew (repo harden gate) | **FAIL: 58 pins at the ss corner only** (was 134; tt/ff clean). TT does not check slew | Blake: fix or record a disposition (audit PHY-01) |
| RTL contract sims (xsim, local) | 9/9 sim points, 510 checks, no coverage errors | done |
| make quick | 5/5 | done |
| make full on the build server (PR gate) | not run | Blake |
| Gate safety, boolean | independent Yosys SAT proof in #46: no leg overlap; reset/ena/kill/OCP force gates low | done (#46) |

## Audit P0 status (from PR #46, docs/reviews/2026-11-27/remediation.md on its branch)

| ID | Status | What closes it |
| --- | --- | --- |
| REL-01 no final GDS in the public repo | open | this candidate (or its post-#46 rebuild) exported to tt/ |
| PHY-01 slow-corner slew | open, improved | 58 left; fix or disposition |
| PWR-01 controller through boost vs watchdog | resolved in #46 (reference firmware) | merge #46 |
| PWR-02 0 %/100 % endpoints leave no blanking for a direct reversal | partial: **your decision** | contract exception, or a qualified external driver interlock |
| ADC-01 unsafe sample timing configurable by any SPI client | partial (host-protected) | enforced device response or independent watchdog, or accept for rev A |
| ANA-01 SAR extraction warnings (88) | partial: **Calvin** | Calvin dispositions the warnings and approves the extraction |

The audit also reports a modelled hazard: a simultaneous 5->20 V input and 15->12 V target change
trips OVP, and the output still peaks at about 18.1 V. Continuous regulation through that
transition is unqualified (board/firmware scope; it does not block the silicon).

## Human-only steps before submission

1. **Decide PR #46.** It changes RTL (dpwm sample-point retime, +10 flops, about +0.24k um2),
   the harden/export scripts and the firmware. If it is merged, rerun the harden on the merged
   head (the config is unchanged), then precheck.
2. **PR #45** (Calvin's schematic fix) and **D-20261118-sar-macro-source** (ip/), then merge
   calvin/sar-front-end.
3. **OK the core_top / regfile contract deltas (rev 11-25)** and **Q8** (HIL loop rates and limits).
4. **tt/**:
   - make the submission repo public;
   - `EXPORT_TO_TT=1 make export` from the chosen candidate;
   - paste Calvin's info.md analog sections, with no PUF;
   - get the TT GitHub Action green;
   - submit.

   Also update the project description in `layout/tt_info_overrides.yaml`. It still says "CV/CC
   controller with on-chip SAR ADC feedback", but since round 2 the loop is in firmware (#46
   edits the same file).
5. **main**: nothing has reached main yet. #43 merged into `rtl/core-top`, its original base.
   Merge `rtl/resize-2x2` into main (a new PR) once #46 is settled.

## Suggested order for the next 48 hours

1. Today: decide #46 and PWR-02. If you merge #46, the agent reruns harden + precheck (about 1 h).
2. In parallel, Calvin dispositions ANA-01 and runs his full-chip LVS on the candidate GDS.
3. Tomorrow (Nov 29): export to tt/, the GitHub Action, submit. Keep Nov 30 as buffer.
