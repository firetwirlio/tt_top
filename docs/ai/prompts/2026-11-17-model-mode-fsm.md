# 2026-11-17 Model update for the accepted mode_fsm / cv_cc deviations

Given by: Blake, through the main Claude Code session (relayed to a subagent), session https://claude.ai/code/session_017aufNXGYbNVn44daf9JBvs

## Prompt (as relayed)
Update the Python reference model only (hil/model/). Don't read rtl/src or rtl/tb, and don't edit
docs/contracts/, hil/vectors/, tt/, ip/. Start from origin/contracts/drafts-1117 (PR #33), branch
model/mode-fsm-1117.

Blake accepted (2026-11-17) the deviations in docs/ai/contract-drafts/mode_fsm.md and cv_cc.md:
1. d1 capped at period - 1 counts in every mode (Q1 never on for a full period).
2. Integer boost mapping d2 = u - F replaces the continuity offset.
3. MODE_HYST semantics: buck_bb = buck-leg off margin, bb_boost = bb span, both in counts, reset 25/50,
   fixed hysteresis 40 u-LSB.
4. Integrator clamp = 2 * INT_LIMIT (INT_LIMIT = 3500 reproduces int_limit 7000).
5. Gain scheduling: GAIN_BOOST shifts in boost give (32, 4); buck-boost uses the buck gains (16, 8).

Update psumodel (ModeMapper, controller) to match the contracts exactly and update the tests so make
quick passes (don't weaken checks; explain legitimate expected-value changes in the commit). Re-run E1
boost and E1 buck-boost with KP 16. Report whether bb at (16, 8) stays stable and how big the ~1 %
ratio step at the bb/boost boundary is in output-voltage terms. Add a short finding to
hil/model/README.md. Log this prompt, commit, push, open a PR against contracts/drafts-1117. Do not merge.

## Result
- psumodel: integer ModeMapper (mode_fsm mapping, mode_force, reset), Mapping holds the MODE_HYST
  fields, controller `mode_gains` / `int_clamp`, gains in register form.
- Tests: 11 -> 14 checks; the T2 continuity check now asserts the accepted -1.63 % step.
- Report regenerated; README finding 4.
