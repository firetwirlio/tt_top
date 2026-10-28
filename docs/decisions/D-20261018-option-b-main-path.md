---
id: D-20261018-option-b-main-path
title: Option B main path with FPGA HIL plant model and CV/CC bench PSU demo
status: accepted
date: 2026-10-18
author: Blake
approver: Blake
scope: project, rtl, analog, hil
supersedes: []
---
## Context
The 10-20 options plan compared Options A, A-plus, B, C and D for this shuttle.

## Decision
Build Option B: a 4-switch buck-boost controller with on-chip SAR feedback, demonstrated as a CV/CC bench power supply. Adopt an FPGA hardware-in-the-loop plant model. SAR channel 2 measures output current.

## Alternatives
Option D (multiphase buck), Option A (sigma-delta + PUF), Option A-plus (secure power monitor) and Option C (SerDes transceiver). All parked; see docs/plan/project-options-plan.md.

## Justification
Recorded in the plan-revA decisions log. The options plan rates B as the strongest combined story: power controls for Blake, data-converter layout for Calvin.

## Keep in mind
- SAR ch0 = Vout (ua[0]), ch1 = Iout (ua[1]).
- The HIL plant model is what proves loop and ADC choices before silicon.

## Links
- docs/plan/plan-revA.md (Direction)
- docs/plan/project-options-plan.md

## Superseded by
