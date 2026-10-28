---
id: D-20261026-repo-and-build-gate
title: Private main repo with public tt/ submodule; agents run locally; PR gate is make full on Blake's PC
status: accepted
date: 2026-10-26
author: Blake
approver: Blake
scope: repo, process
supersedes: []
---
## Context
TT needs a public submission repo for its app and Actions. We also needed a place for AI agents to run and a PR gate.

## Decision
The main repo is private and `tt/` is a public submodule. No AI secrets live in GitHub; agents run locally in Claude Code. The PR gate is a full build on Blake's PC (`build/full` status) with no required approval.

## Alternatives
A public main repo (the 10-26 reviewer's recommendation: free branch protection and Actions, reviewer access). Machine accounts with required approval.

## Justification
Recorded in the plan-revA decisions log. Private stays private; peer reviewers get read access. Self-approval is fine for two people, so required approval was dropped.

## Keep in mind
- Only `make export` writes `tt/`, after `make full` passes on main.
- `build/full` green is trusted, not enforced (anyone with write access can post a status).
- Branch protection on a private repo needs GitHub Pro or Team.

## Links
- docs/repo-structure.md (Decisions so far, Build server, GitHub plan note)
- docs/reviews/review-2026-10-26.md

## Superseded by
