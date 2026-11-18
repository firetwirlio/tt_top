# 2026-11-17 RTL for sar_if, spi_master, adc_sel, dbg_mux

Given by: Blake, through the main Claude Code session (relayed to a subagent), session https://claude.ai/code/session_017aufNXGYbNVn44daf9JBvs

## Prompt (as relayed)
ROLE=implementer. Read CLAUDE.md first and obey it: implementer writes rtl/src/** from the
contract only and never reads rtl/tb/ or hil/vectors/. Never edit docs/contracts/, tt/, ip/,
generated regmap files, sim limits. No parallel multipliers or wide registers (keep every
register to its minimum width). VHDL-2008, one clock domain, async inputs through 2-FF
synchronizers.

Task: RTL for sar_if, spi_master, adc_sel, dbg_mux.
- git fetch; start from origin/contracts/drafts-1117 (PR #33). Branch rtl/sar-spim-adcsel-dbg.
- Contracts: docs/ai/contract-drafts/{sar_if,spi_master,adc_sel,dbg_mux}.{md,yaml}; treat each
  open question's proposed default as the answer. Also docs/architecture.md,
  rtl/regmap/regmap.yaml + rtl/regmap/gen/regmap_pkg.vhd (use its constants),
  D-20261117-sar-vout-only.
- PR #32 (origin/rtl/safety-regfile-protect) adds rtl/src/sync2/sync2.vhd. Reuse it: merge or
  cherry-pick that file only (don't read anything under rtl/tb). Prefer sync2 over
  ip/general-cores for consistency.
- Follow the patterns in rtl/src/dpwm and rtl/src/spi_slave. Don't wire into tt_um_cdbn_psu yet.
- Run make quick (must pass). Use ghdl to analyze/elaborate and ghdl --synth + yosys stat for a
  per-entity FF/cell count.
- Log the prompt here. Commit, push, open a PR with gh, base contracts/drafts-1117, title
  "sar_if, spi_master, adc_sel, dbg_mux RTL from the draft contracts". Do not merge. Report: PR
  URL, FF/cell per entity, contract questions.

## Result
- rtl/src/{sar_if,spi_master,adc_sel,dbg_mux}/*.vhd; rtl/src/sync2/sync2.vhd taken file-only
  from PR #32 (identical content, so the two PRs merge cleanly).
- FF/cell counts and contract questions are in the PR body.
