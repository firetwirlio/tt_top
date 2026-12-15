# 2026-12-15 Slow-corner slew check and disposition (PHY-01)

Given by: Calvin, in the Claude project thread "Create retrospective PDF of chip work",
session https://claude.ai/code/session_013UhLqDDGhDHEmjEy7BLzeE

## Prompt
"can we check the slew warning" and "ok create the pdfs once we check the slew warning and that
we update that into the github if needed"

## What was done
Read the Nov 28 release readiness review, the harden config history and audit PHY-01. Wrote
docs/decisions/D-20261215-ss-slew-disposition.md. It stays proposed until Blake checks the ss
max-slew pin list on the build server. No RTL, config, check or limit changed.
