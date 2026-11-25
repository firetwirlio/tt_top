# 2026-11-17 RTL for gate_safety, regfile, protect (issue #8)

Given by: Blake's lead session (Claude Code), to an implementer subagent, session
https://claude.ai/code/session_017aufNXGYbNVn44daf9JBvs

## Prompt
ROLE=implementer. Read CLAUDE.md first and obey it: implementer writes rtl/src/** from the
contract only and never reads rtl/tb/ or hil/vectors/. Never edit docs/contracts/, tt/, ip/,
generated regmap files or sim limits. No parallel multipliers or wide registers in rtl/src.
VHDL-2008, one clock domain, all async inputs through 2-FF synchronizers (write a tiny
in-house synchronizer; CERN general-cores is approved but not yet in ip/).

Task: RTL for gate_safety, regfile, protect (issue #8).
- Start from origin/model/python-ref; branch rtl/safety-regfile-protect.
- Contracts (drafts with Blake's answers of 2026-11-17, treat as final):
  docs/ai/contract-drafts/{gate_safety,regfile,protect}.{md,yaml}; also docs/architecture.md,
  rtl/regmap/regmap.yaml, rtl/regmap/gen/regmap_pkg.vhd (constants, never literals),
  D-20261117-vset-clamp.
- Follow the rtl/src/dpwm and rtl/src/spi_slave pattern; register the new files where the
  existing ones are registered for lint; don't wire them into tt_um_cdbn_psu yet.
- gate_safety hard rules: Q1..Q4 low combinationally on ena=0, rst_n=0, hw_kill_n=0, ocp_n=0
  or a latched fault; final AND is the last logic; HS/LS never both high, overlap forces both
  low; watchdog on Q1 and Q3 only.
- Minimal counter widths. make quick must pass; ghdl analyze/elaborate/--synth each entity.
- Commit, push, PR against model/python-ref titled "gate_safety, regfile, protect RTL from the
  draft contracts (issue #8)". Don't merge. Contract ambiguities under "Contract questions".

## Result
- rtl/src/sync2, gate_safety, protect, regfile. Lint picks up every tracked .vhd (no list to
  edit); like dpwm and spi_slave they are not in layout/digital/tt_um_cdbn_psu/sources.txt.
- PR body lists the contract questions and the GHDL/Yosys size estimates.
