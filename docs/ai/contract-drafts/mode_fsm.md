# Contract: mode_fsm

> **Removed from silicon 2026-11-20 (D-20261120-area-cuts-round2, firmware loop).** Not instantiated in core_top; the RTL is deleted from rtl/src on rtl/resize-2x2 and kept in history (branch rtl/cvcc-modefsm) for rev B. Firmware now does what this block did.

Status: **draft** (agent, Opus 5.5, 2026-11-17). Needs Blake's approval.
Machine-readable copy: `mode_fsm.yaml`. Reference behaviour: hil/model/psumodel/dpwm.py (`ModeMapper`); the differences are listed below.
Sources: docs/plan/plan-revA.md (mode FSM buck / buck-boost / boost with hysteresis); docs/architecture.md "Control loops"; regmap CTRL.mode_force, CTRL.loop_en, MODE_HYST, PWM_PERIOD, DUTY_BUCK, DUTY_BOOST, DUTY_ACT, STATUS.mode_cur; dpwm contract (d >= period = active switch on all period); gate_safety draft REQ-09 (Q1 max-on watchdog).

Decides the operating mode from the controller output `u` with hysteresis, and maps `u` to the two leg duties (d1 buck leg, d2 boost leg) for dpwm. In open loop it passes DUTY_BUCK and DUTY_BOOST through.

## Interface
| Port | Dir | Width | Description |
|---|---|---|---|
| clk, rst_n | in | 1 each | |
| loop_en | in | 1 | CTRL.loop_en: 1 closed loop, 0 open loop |
| run | in | 1 | Same `run` as cv_cc (enabled AND loop_en AND no fault) |
| mode_force | in | 2 | CTRL.mode_force: 0 auto, 1 buck, 2 buck-boost, 3 boost |
| u, u_valid | in | 13, 1 | From cv_cc |
| period | in | 10 | Applied PWM_PERIOD |
| buck_bb | in | 8 | MODE_HYST.buck_bb: buck-leg off margin in bb mode, clk counts |
| bb_boost | in | 8 | MODE_HYST.bb_boost: boost-leg duty span of the bb region, clk counts |
| duty_buck, duty_boost | in | 14 each | Applied DUTY_BUCK, DUTY_BOOST (10.4), open loop |
| d1, d2 | out | 14 each | To dpwm, 10.4 (1/16 clk counts), registered |
| mode_cur | out | 2 | STATUS.mode_cur: 1 buck, 2 bb, 3 boost; 0 in open loop. Also cv_cc `mode` |
| duty_act | out | 14 | DUTY_ACT: `u` in closed loop, `duty_buck` in open loop |

Generic: `HYST` = 40 u-LSB (model `Mapping.hyst` 0.01 x 16 x 250).

## Mapping (all integers in 1/16 clk counts)
- F = 16 * period. T1 = 16 * max(period - buck_bb, 0). S = 16 * bb_boost. T2 = T1 + S. D1MAX = F - 16 (one count below 100 %). D2MAX = F - (F >> 2) (75 %).
- Transitions, auto only, evaluated once per `u_valid`, at most one step per update:
  - buck -> bb when u > T1 + HYST
  - bb -> buck when u < T1 - HYST, otherwise bb -> boost when u > T2 + HYST
  - boost -> bb when u < T2 - HYST
- Duties, computed after the transition from the same `u`:
  - buck: d1 = min(u, T1 + HYST, D1MAX), d2 = 0
  - bb: d1 = min(T1, D1MAX), d2 = clamp(u - T1, 0, D2MAX)
  - boost: d1 = D1MAX, d2 = clamp(u - F, 0, D2MAX)
- With the model defaults (period 250, buck_bb 25, bb_boost 50) the thresholds equal the model's (T1 = 3600, T2 = 4400). The differences from `ModeMapper`, all in the integer-only direction:
  - boost d1 = F - 16 instead of F, so Q1 turns off every period and the Q1 watchdog doesn't trip
  - boost d2 = u - F instead of u - T2 + 0.111 F (no division; M steps by about 1 % at T2, inside the hysteresis band)
  - every d1 is capped at D1MAX

## Behaviour
- Open loop (`loop_en` = 0): d1 = `duty_buck`, d2 = `duty_boost`, `mode_cur` = 0, updated every clk. The u path is ignored.
- Closed loop with `run` = 0: d1 = d2 = 0. The mode is set to buck (auto) or to `mode_force`.
- Closed loop with `run` = 1: the mode is `mode_force` when it is nonzero, else the auto FSM. d1 and d2 follow the mapping on each `u_valid`.
- Clock/reset: in reset, d1 = d2 = 0, `mode_cur` = 0 (loop_en resets to 0), and `duty_act` = 0. The auto FSM state resets to buck.
- Latency: d1, d2 and `mode_cur` update <= 2 clk after `u_valid`, all in the same clk. dpwm applies d1/d2 at its next period start (REQ-dpwm-07).

## Requirements
| ID | Requirement | Limit |
|---|---|---|
| REQ-mode_fsm-01 | In auto mode, transitions follow the four rules above exactly, at most one step per `u_valid`. u sweeps up and down across each threshold +-(HYST+1) show the transition at the first u past the band and none inside it. | +-0 u-LSB; 0 extra transitions |
| REQ-mode_fsm-02 | d1 and d2 equal the mapping for the current mode. Tested with 10000 random (u, period, buck_bb, bb_boost) with period >= 32, in every mode. In closed loop, d1 <= F - 16 and d2 <= D2MAX always. | 0 errors; 0 limit violations |
| REQ-mode_fsm-03 | With `mode_force` = 1, 2 or 3, `mode_cur` equals `mode_force` for every u, and the duties use that mode's mapping. Going back to 0 resumes auto from the current mode. | 0 violations |
| REQ-mode_fsm-04 | With `loop_en` = 0, d1 = `duty_buck`, d2 = `duty_boost` and `mode_cur` = 0, independent of `u`, `u_valid` and `run`. | 0 errors |
| REQ-mode_fsm-05 | In closed loop with `run` = 0, d1 = d2 = 0 within 2 clk, and the auto state returns to buck. | <= 2 clk |
| REQ-mode_fsm-06 | d1, d2 and `mode_cur` change only <= 2 clk after a `u_valid` (closed loop), all in the same clk. They never change between updates. | 0 torn updates |
| REQ-mode_fsm-07 | In closed loop `duty_act` follows the `u` port directly (zero-extended, not latched; cv_cc changes `u` only on `u_valid`), and = `duty_buck` in open loop. Issue #40: live reading (Blake, 2026-11-18). | 0 errors |

## Out of scope
- PWM generation, dead time and dither (dpwm). Gate interlock and watchdog (gate_safety).
- Choosing MODE_HYST values (firmware: buck_bb = 25, bb_boost = 50 reproduce the model at 200 kHz).

## Answered questions (Blake, 2026-11-17: all as proposed)
- Q1: cap d1 at period - 1 counts in every mode; update hil/model `ModeMapper` to match. Q1 stays under the watchdog. Open for the board (not the RTL): does the Q1 high-side driver need a bootstrap refresh?
- Q2: MODE_HYST semantics as proposed; regmap reset changed to buck_bb = 25, bb_boost = 50.
- Q3: integer boost mapping d2 = u - F; the model gets updated and E1 boost re-run.
- Q4: as proposed.

### Original questions
- Q1 (needs Blake). The model drives d1 = 100 % in boost, which holds Q1 on continuously. Then the gate_safety Q1 max-on watchdog (REQ-gate_safety-09, Q1 not exempt) trips in every boost run. Proposed: cap d1 at period - 1 counts (Q1 off for dt_rise + 1 clk each period), and update hil/model `ModeMapper` to match. The alternative is exempting Q1 from the watchdog in boost, which is a safety-logic change. Also, should the board's Q1 high-side driver get a bootstrap refresh (Q2 on briefly)? This cap doesn't give one.
- Q2 (needs Blake). MODE_HYST semantics. The regmap names the fields as thresholds and leaves the units open. Proposed: buck_bb = buck-leg off margin in counts and bb_boost = bb span in counts, so the thresholds follow PWM_PERIOD without a multiplier. The hysteresis width is a fixed generic (40 u-LSB), because the register has no field left for it. The reset values (0, 0) make bb mode useless (T1 = F), so firmware must write 25/50. Change the regmap reset to 25/50?
- Q3. Proposed: the integer boost mapping d2 = u - F replaces the model's continuity offset (u - T2 + 0.111 F). M steps by about 1 % at the bb/boost boundary. This needs the model updated and E1 boost re-run before HIL golden vectors use it.
- Q4. Proposed: in open loop, `mode_cur` reports 0 ("none"), and `duty_act` reports DUTY_BUCK.
