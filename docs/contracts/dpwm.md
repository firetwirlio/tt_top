# Contract: dpwm

Status: **approved** (Blake, 2026-11-17). Drafted by agent (Opus 5.5, 2026-10-28). Open questions taken as proposed. A change now needs a decision record.
Machine-readable copy: `dpwm.yaml`. Reference behaviour: hil/model/psumodel/dpwm.py (`dithered`, `leg_segments`).
Sources: docs/plan/plan-revA.md (2x DPWM, programmable dead time, 4-bit dither); regmap PWM_PERIOD, DUTY_*, DEADTIME, ADC_CFG.

Two trailing-edge PWM legs sharing one period counter. Each leg has an active switch and a complementary switch with dead time between them: the buck leg's active switch is Q1 (HS) with Q2 complementary, and the boost leg's active switch is Q3 (LS) with Q4 complementary. Also produces the period-boundary and ADC sample strobes.

## Interface
| Port | Dir | Width | Description |
|---|---|---|---|
| clk, rst_n | in | 1 each | |
| period | in | 10 | Applied PWM_PERIOD (counts) |
| d1, d2 | in | 14 each | Buck-leg and boost-leg duty, 10.4 (integer counts + 4-bit dither) |
| dt_rise, dt_fall | in | 5 each | Applied DEADTIME, counts |
| dither_en | in | 1 | CTRL.dither_en |
| sample_point | in | 10 | ADC_CFG.sample_point |
| pwm_q | out | 4 | Q1..Q4 before gate_safety (bit 0 = Q1), registered |
| period_end | out | 1 | One-clk strobe in the last count of each period |
| sample_strobe | out | 1 | One-clk strobe when the counter equals `sample_point` |
| period_index | out | 4 | Period counter mod 16 (dither phase) |

Per leg, with c = counter (0 .. period-1) and d = this period's integer duty (after dither):
- d = 0: complementary switch on for the whole period, active switch off.
- d >= period: active switch on for the whole period, complementary off.
- Otherwise: active on for dt_rise <= c < d, complementary on for d + dt_fall <= c < period, both off elsewhere.
- Dither: d = int + 1 when bitrev4(period_index) < frac, else int.

## Requirements
| ID | Requirement | Limit |
|---|---|---|
| REQ-dpwm-01 | Period is exactly `period` clk; `period_end` pulses once per period. | 0 errors |
| REQ-dpwm-02 | Each leg's on-times match the rule above for d in {0, 1, dt_rise, dt_rise+1, period/2, period-dt_fall-1, period-1, period}. | +-0 clk |
| REQ-dpwm-03 | Active and complementary switches of a leg are never on together, for every d, dt_rise and dt_fall (including 0). | 0 violations |
| REQ-dpwm-04 | With dither_en = 1, the mean integer duty over 16 periods equals int + frac/16 exactly, for all 16 frac values. | exact |
| REQ-dpwm-05 | With dither_en = 0, the fraction is ignored. | 0 errors |
| REQ-dpwm-06 | `sample_strobe` fires once per period at counter = `sample_point`; none if `sample_point` >= `period`. | +-0 clk |
| REQ-dpwm-07 | New `period`, `d1`, `d2`, `dt_*` values take effect only at the start of a period (no partial periods). | 0 violations |
| REQ-dpwm-08 | After reset all `pwm_q` = 0 until the first full period starts. | 0 violations |
| REQ-dpwm-09 | `pwm_q` matches hil/model/psumodel/dpwm.py for 1000 random (d1, d2, dt, dither) settings over 16 periods each. | 0 mismatches |

## Out of scope
- Gate allow / interlock enforcement (gate_safety).
- Mode selection and the u -> (d1, d2) mapping (mode_fsm).
- Adaptive dead time and the delay line (cut from silicon).

## Open questions for the approver
- Q1. With d = 0 the complementary switch is on all period (proposed, matches the model). For the boost leg that means Q4 is held on in buck mode. Confirm that's the intended buck-mode behaviour, which affects gate_safety Q3 (watchdog).
- Q2. The dead time at the start of a period (c < dt_rise) also applies when the previous period ended with the active switch on (d >= period). Proposed: yes, keep the rule simple. It costs dt_rise of duty only at the 100 % boundary.
