# 2026-11-17 PR/issue review, contract approvals, decisions from Blake's notes

Given by: Blake, in Claude Code, session https://claude.ai/code/session_017aufNXGYbNVn44daf9JBvs

## Prompts
1. "open up the prs in order that i need to review them to continue the project"
2. "pull up the issues in a report I can review in vscode. Also pull up a place I can review the
   contracts that need to be copied."
3. "i put comments starting with BN for you to take action on. approve the safe contracts, move them
   where they need to go. for the gate safety qs 1 force both low 2 whatever is simpler 3 go with
   your recc 3 proposed. then get a move on with the rest of the impl. note calvin said something
   about clocking blocks being an issue in his design, take a look at his commits and see if
   there's anything I can do on my end that would simplify the blocker"

BN notes in the issue report:
- #18: "WE'll do option 2 clamp in code."
- #6: "were behind schedule so go with easiest solution, probably fallback."
- #17: "done. you should change the top module width, but check calvins edits and do a super
  simple PR if you have to."
- #24: "we need to cut some scope so whatever is simplist here. use ip submodules but document it.
  again OK to use, but be sure to cite the license as educational."

## Result
- Approved and moved to docs/contracts/: dpwm, spi_slave (every REQ already covered by sim
  points) and hil_plant (all 13 REQs covered).
- Merged the stranded PR #30 RTL (verif/dpwm-spi), plus bootstrap and main, into
  model/python-ref.
- Answers recorded in the gate_safety, regfile and protect drafts. They get approved once
  their sim points exist.
- D-20261117-vset-clamp, D-20261117-sar-vout-only (new). D-20261029-cern-general-cores is now
  accepted, and ip/README.md was added. The submodule add itself was blocked by the agent
  permission layer and is left for Blake.
