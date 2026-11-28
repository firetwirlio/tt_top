# 2026-11-17 Contract testbenches for cv_cc and mode_fsm (ROLE=verifier)

Given by: Blake, through the main Claude Code session (relayed to a subagent), session https://claude.ai/code/session_017aufNXGYbNVn44daf9JBvs

## Prompt (as relayed)
ROLE=verifier. Read CLAUDE.md and obey it: the verifier writes rtl/tb/** from the contract only and
never reads rtl/src/. Never edit docs/contracts/, tt/, ip/, generated regmap files, hil/vectors/.

Task: contract testbenches and sim points for cv_cc and mode_fsm. Start from
origin/contracts/drafts-1117 (PR #33), branch verif/cvcc-modefsm. Contracts:
docs/ai/contract-drafts/{cv_cc,mode_fsm}.{md,yaml}; Blake accepted every proposal, treat them as
final. A parallel agent updates hil/model/ to the accepted deviations; compute golden numbers in
the TB or a small Python helper from the contract text, not from the old model. Follow the
rtl/tb/dpwm and rtl/tb/spi_slave patterns (SV TB, run_*_tb.sh for xsim, @@CHECK protocol) and their
verif/simpoints.yaml entries (set: full, owner: blake). Cover every REQ id. cv_cc is bit-serial:
check the latency limits and the min-select / anti-windup / soft-start / bumpless behaviour. No
RTL exists yet; the TBs must parse with xvlog --sv. Run make quick. Log this prompt, commit, push,
open a PR against contracts/drafts-1117 ("Contract testbenches: cv_cc, mode_fsm"). Do not merge.

Mid-task update (coordinator): the cv_cc draft changed U_MAX from 6950 to 7000 (898e01f); merge it
and make checks follow the generic. After the PR: if origin/rtl/cvcc-modefsm exists, run the
benches against it as a black box (scratch merge, runner --only) and report.

## Result
- rtl/tb/cv_cc/ (tb_cv_cc.sv, run_cv_cc_tb.sh) and rtl/tb/mode_fsm/ (tb_mode_fsm.sv,
  run_mode_fsm_tb.sh); reference models inside the TBs, written from the contract arithmetic.
- verif/simpoints.yaml: rtl.cv_cc.contract, rtl.mode_fsm.contract (set full, owner blake, no limits).
- Both benches were exercised against throwaway behavioural mocks (not committed) and against
  mutated mocks (latency 120 clk, no anti-windup) to confirm the checks fire.
