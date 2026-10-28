---
id: D-20261026-contract-verification
title: Contract-based verification with isolated verifier and implementer agents
status: accepted
date: 2026-10-26
author: Blake
approver: Blake
scope: rtl, verif, process
supersedes: []
---
## Context
A testbench written by the agent that wrote the RTL tends to test what the RTL does, not what it should do.

## Decision
The verifier and implementer agents work from the same human-approved contract, each isolated from the other's work. A fresh triage agent routes failures as IMPL, TEST, CONTRACT or ENV.

## Alternatives
Not recorded in the plan.

## Justification
Recorded in the plan-revA decisions log; rationale in dev-process.md 1b.

## Keep in mind
- Isolation is physical: sparse worktrees, Claude Code deny rules, and the role pre-commit hook.
- Every REQ maps to at least one check, and a check-count regression rejects a run.
- A REQ that bounces IMPL/TEST twice becomes CONTRACT, and a human decides.

## Links
- docs/dev-process.md (1b)
- docs/bootstrap.md (4. Running the contract split by hand)

## Superseded by
