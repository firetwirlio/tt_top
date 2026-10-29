## Summary
<!-- What this PR does, in one or two sentences. -->

## Links
- Plan section: <!-- docs/plan/plan-revA.md §... -->
- Tasks / issues: <!-- T-NN, #NN -->
- Contracts: <!-- docs/contracts/<block>.md -->
- Decisions touched: <!-- D-YYYYMMDD-<slug> (new, superseded, or relied on) -->
- Deviations: <!-- docs/plan/deviations/DEV-... or none -->

## Sim points
- Added: <!-- ids -->
- Changed limits (human only): <!-- ids + why, or none -->

## Checks
- [ ] `make quick` passes locally
- [ ] `make full` posted as `build/full` on this commit (Blake's PC)
- [ ] No edits to tt/, ip/, generated regmap files, docs/contracts/, hil/vectors/ or sim limits (unless a human made them)
- [ ] Gate-safety, pinout, regmap address or safety/fault changes have a needs:decision issue
- [ ] Prompt logged in docs/ai/prompts/ (agent work)
