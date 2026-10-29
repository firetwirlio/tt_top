---
id: D-20261026-escalation-ladder
title: Escalation ladder Haiku x4, Opus x3, Fable x3 (manual start), then human
status: accepted
date: 2026-10-26
author: Blake
approver: Blake
scope: process
supersedes: []
---
## Context
Agents need a bounded number of attempts on a stuck task before a human is pulled in.

## Decision
Per task: Haiku x4, then Opus x3, then Fable x3 (Blake starts it manually), then a human. Build and PR-stage failures start at Opus.

## Alternatives
Dropping the Fable step, and fewer attempts near the deadline (both raised by the 10-26 reviewer).

## Justification
Recorded in the plan-revA decisions log. The Fable step costs nothing until Blake starts it. Possible later additions: planner-assigned task type (mechanical vs design) and a wall-clock cap.

## Keep in mind
- Attempts count per task, not per sim point; a rejected duplicate approach still counts.
- Decision-type problems skip the ladder and go straight to a human.

## Links
- docs/dev-process.md (2. Escalation ladder)
- docs/reviews/review-2026-10-26.md

## Superseded by
