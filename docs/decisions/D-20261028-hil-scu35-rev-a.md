---
id: D-20261028-hil-scu35-rev-a
title: HIL on the SCU35 kit, agent-driven via the AMD plugin/MCP; aggressive schedule kept; plan rev A
status: accepted
date: 2026-10-28
author: Blake
approver: Blake
scope: hil, fpga, plan
supersedes: []
---
## Context
The HIL rig needed a board, and the plan drafts from 10-17 to 10-26 needed one frozen revision.

## Decision
Run HIL on an AMD Spartan UltraScale+ SCU35 kit on the build server, programmed and debugged by agents through the AMD agent plugin and MCP server. Keep the aggressive schedule. Freeze the plan as rev A.

## Alternatives
Not recorded in the plan.

## Justification
Recorded in the plan-revA decisions log. The plan's rough FPGA budget (controller + plant + models + host) fits the SU35P with room for a small ILA.

## Keep in mind
- Only `make hil` results count as sim point results; interactive MCP debug does not.
- One thing drives the board at a time (`make hil` takes a lock file).
- Pin the Vivado, plugin and MCP server versions in env/.

## Links
- docs/plan/plan-revA.md (Pre-tapeout verification: FPGA HIL)
- env/versions.txt

## Superseded by
