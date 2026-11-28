---
id: DEV-20261120-firmware-loop
title: CV and CC control loops move from silicon to firmware
date: 2026-11-20
author: agent (Claude Opus 5.5), for Blake
status: accepted
approver: Blake (2026-11-20)
plan_section: docs/plan/plan-revA.md scope "CV/CC" (digital control loop in silicon)
decision: D-20261120-area-cuts-round2
---
## Plan says
plan-revA scope: a CV/CC bench-PSU controller in silicon (digital PI loop, mode FSM, soft start).

## What changes
The digital core no longer has a control loop. Silicon keeps the DPWM (2 legs, dead time, 4-bit
dither), gate safety, OVP/UVP/digital OCP, the pin OCP, the SAR interface, the external ADC master
and the SPI register file. Firmware reads SAR_V / EXT_V / EXT_I and writes DUTY_BUCK / DUTY_BOOST.
CC was already in firmware (D-20261118-area-cuts).

## Why
After round 1 the core was 38.0k um2 against 17 to 19k um2 of cells beside Calvin's 190 um SAR
block. Only the firmware loop fits (20.0k um2 pre-placement).

## Impact
- fw/: new firmware loop task (CV PI, soft start, mode choice, boost clamp, CC), seeded from
  hil/model/psumodel/controller.py.
- hil/: the closed-loop HIL test runs the loop on the host/MCU side (REQ-core_top-15).
- Demo: bench PSU still works; its loop bandwidth is set by the MCU and SPI, not the chip.
