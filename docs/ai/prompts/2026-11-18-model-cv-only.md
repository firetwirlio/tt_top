# 2026-11-18 Model CV-only, firmware-CC experiment, HIL sar_model handshake, architecture SAR section

Given by: Blake, through the main Claude Code session (relayed to a subagent), session https://claude.ai/code/session_017aufNXGYbNVn44daf9JBvs

## Prompt (as relayed)
Repo ttsky26d-psu. Read CLAUDE.md. You update the Python model and the FPGA HIL models only. Don't
read rtl/src or rtl/tb, and don't edit docs/contracts/, hil/vectors/, tt/, ip/. Give every scratchpad
file a unique prefix, such as model-r18-.

git fetch; branch model/cv-only-1118 from origin/contracts/rev-1118 (PR #41). Merge
origin/model/mode-fsm-1117 (PR #36, the updated model) into it first. Read D-20261118-area-cuts,
D-20261118-sar-handshake, and docs/ai/contract-drafts/{cv_cc,sar_if,core_top}.md.
1. hil/model: add a CV-only controller mode matching the new cv_cc contract exactly (no CC loop). Keep
   the CC code path only if the tests or experiments still need it, and make CV-only the default.
   Re-run the E1 experiments (buck, buck-boost, boost) in CV-only mode, and add a firmware-CC
   experiment: firmware reads Iout every N periods (N about 10, matching ext ADC + SPI latency) and
   lowers VSET to hold Iout <= a limit. Report how well it holds the current and how fast it reacts
   to a load step. make quick must pass. Don't weaken checks; if an expectation legitimately changes,
   say why in the commit.
2. HIL sar_model (find it under fpga/hil or hil/; architecture.md "FPGA HIL mapping"): update it to
   the new handshake:
   - sar_start is a level; the conversion is triggered by the sar_clk low pulse (it samples while
     high, converts while low).
   - DONE rises some programmable time into the low phase and holds the data stable until the next
     conversion.
   - Inverted two's-complement coding (the inverse of raw XOR 0x7F).
   - About 88 codes over 0.7-1.75 V.
   Run the HIL harness sim point (python3 verif/runner/run.py --set full --only hil.harness.sim) if
   it uses sar_model; xsim is installed locally. Run `git submodule update --init tt` first if tt/
   is empty.
3. docs/architecture.md "SAR interface" section: rewrite it to match D-20261118-sar-handshake, and
   note Vout-only SAR and CV-only silicon in the block diagram notes.
Log the prompt in docs/ai/prompts/2026-11-18-model-cv-only.md. Commit, push, open PR base
contracts/rev-1118 titled "Model CV-only, firmware-CC experiment, HIL sar_model handshake,
architecture SAR section". Do not merge. Report: PR URL, firmware-CC results, the harness sim
result, issues.

## Result
- psumodel: `Controller.cv_only` (default True) runs the cv_cc CV-only arithmetic. The legacy CV/CC
  path stays only for E4's comparison row. New `psumodel/firmware.py` (firmware CC loop), wired in
  through `Scenario.firmware`.
- Tests: 14 -> 20 checks (CV-only default, equivalence with the contract's CC-disable setup,
  anti-windup, firmware poll timing, user-VSET cap, closed-loop CC hold).
- Report regenerated: E1/E2/E5 unchanged, E3 changed (the old KD instability came from the CC loop),
  E4 is now firmware CC. README finding 5.
- sar_model did not exist anywhere in the repo, so fpga/hil/sar_model.vhd is new, with
  fpga/hil/tb/tb_sar_model.sv and the sim point `hil.sar_model.sim` (full set, no limits). The
  harness (hil.harness.sim) doesn't use sar_model. It was run anyway and passes.
- docs/architecture.md: SAR interface section rewritten, plus block diagram notes (CV-only, Vout-only
  SAR, PUF dropped) and the control-loops line.
