# Contract: cv_cc

Status: **draft** (agent, Opus 5.5, 2026-11-17). Needs Blake's approval.
Machine-readable copy: `cv_cc.yaml`. Reference behaviour: hil/model/psumodel/controller.py (`CvCcController.step`), formats from hil/model/psumodel/params.py (`Format`).
Sources: docs/plan/plan-revA.md (CV + CC loops, min-select, anti-windup, soft-start, bit-serial MAC, bumpless crossover, D term only if needed: it isn't, per hil/model/README.md E3); docs/architecture.md "Control loops"; D-20261117-vset-clamp; regmap VSET, ISET, KP_V, KI_V, KP_I, KI_I, GAIN_BOOST, INT_LIMIT, SS_RATE, STATUS.

Two integer PI loops: CV on `adc_v` and CC on `adc_i`. They are computed once per fresh ADC pair on one shared bit-serial MAC. The lower output wins, the losing integrator tracks the applied output, and the CV reference ramps up at SS_RATE.

## Interface
| Port | Dir | Width | Description |
|---|---|---|---|
| clk, rst_n | in | 1 each | |
| run | in | 1 | enabled AND CTRL.loop_en AND no fault latched (core_top). 0 = hold the reset state |
| pair_valid | in | 1 | From adc_sel: start one update |
| adc_v, adc_i | in | 12 each | Loop codes, unsigned |
| vset | in | 12 | Applied VSET (already min(VSET, OVP_LIM), REQ-regfile-11) |
| iset | in | 12 | ISET.code |
| kp_v, ki_v, kp_i, ki_i | in | 8 each | Gain registers, unsigned |
| gain_boost | in | 8 | GAIN_BOOST.scale: [1:0] = KP left shift, [5:4] = KI right shift, in boost mode only. Other bits ignored |
| int_limit | in | 12 | INT_LIMIT.limit; integrator clamp = 2 * int_limit (u-LSB) |
| ss_rate | in | 8 | SS_RATE.step, codes per update |
| mode | in | 2 | mode_cur from mode_fsm (1 buck, 2 buck-boost, 3 boost), sampled at `pair_valid` |
| u | out | 13 | Controller output, unsigned, in 1/16 clk counts (the DUTY 10.4 unit), 0 .. U_MAX |
| u_valid | out | 1 | One-clk strobe: `u`, `cc_active`, `ss_done` updated |
| cc_active | out | 1 | STATUS.cc_active: the CC loop won the last update |
| ss_done | out | 1 | STATUS.ss_done: vref = vset |

Generics: `U_MAX` = 7000 (params.Format.u_max; with d2 = u - F, F = 4000 at period 250, this gives D2 = 0.75 in boost); `MAC_MAX` = 100 clk (params.Controller.compute_clks).

## Arithmetic (one update; integers, `>>` is an arithmetic shift with floor)
1. Soft start: if vref < vset then vref = min(vset, vref + ss_rate); if vref > vset then vref = max(vset, vref - ss_rate).
2. Gains for this update: if mode = 3 (boost), KP' = KP << gain_boost[1:0] and KI' = KI >> gain_boost[5:4], for both loops. Otherwise KP' = KP and KI' = KI.
3. Errors (13-bit signed): ev = vref - adc_v, ei = iset - adc_i.
4. Per loop: p = (KP' * e) >> 8. i = acc >> 12. out = p + i. acc is signed with 12 fraction bits, clamped to +-(L << 12) with L = 2 * int_limit.
5. Min-select: cc = (out_i < out_v). A tie goes to CV. u_raw = the winner's out. u = clamp(u_raw, 0, U_MAX).
6. Winner integrates acc = clamp(acc + KI' * e, +-(L << 12)). It skips this when (u_raw >= U_MAX and e > 0) or (u_raw <= 0 and e < 0) (anti-windup).
7. Loser tracks: acc = min(u, L) << 12 (bumpless).

Equivalent model setup: `Format(kp_shift=8, ki_shift=12, kd=0, int_limit=2*INT_LIMIT, u_max=U_MAX)`. `v_gains`/`i_gains` for buck and bb are the register values, and for boost the shifted values above. `ss_rate` = SS_RATE, and the model's `step(adc_v, adc_i, mode)` is called once per `pair_valid`.

- Clock/reset: while `rst_n` = 0 or `run` = 0, the outputs are `u` = 0, `cc_active` = 0, `ss_done` = 0. Internally, vref = 0 and both acc = 0. No `u_valid` is issued.
- Latency: `u_valid` comes <= MAC_MAX clk after `pair_valid`. With sample_point 125, period 250 and the ext ADC frame (spi_master), `u` is ready about 425 clk after the sampled period starts. dpwm applies it at the next period start: a 2-period delay, as tuned in the model.
- Widths implied: acc 26 bits signed; vref 12 bits; out/u_raw 17 bits signed. No internal overflow for any input in range.

## Requirements
| ID | Requirement | Limit |
|---|---|---|
| REQ-cv_cc-01 | While `run` = 1, each `pair_valid` gives exactly one `u_valid`, <= MAC_MAX clk later. There is no `u_valid` without `pair_valid`. `u`, `cc_active` and `ss_done` change only on the `u_valid` clk. | <= 100 clk; 0 extra or missing |
| REQ-cv_cc-02 | `u`, `cc_active` and `ss_done` match the model setup above, update for update. Tested with 20 runs of 2000 updates, each with random register values, modes and ADC codes, including runs that saturate at 0 and U_MAX, win on CC, and change VSET during a run. | 0 mismatches |
| REQ-cv_cc-03 | Anti-windup. Setup: KP_V = 0, KI_V*ev >= 4096 constant, CV winning. `u` rises and then holds at min(U_MAX, 2*INT_LIMIT). After ev changes sign, `u` falls below that level within 2 updates, for any time spent saturated (tested 10 to 10000 updates). | <= 2 updates |
| REQ-cv_cc-04 | Bumpless crossover. With KP_V = KP_I = 0, at the update where `cc_active` changes (either direction), `u` equals the previous `u`. | 0 u-LSB step |
| REQ-cv_cc-05 | Soft start. After `run` rises with vset = V and ss_rate = R > 0, `ss_done` first reads 1 on update ceil(V/R), and vref never steps by more than R per update (seen as `u` in a P-only test with KI = 0). SS_RATE = 0 freezes vref. | +-0 updates |
| REQ-cv_cc-06 | Gain scheduling. In a P-only test (KI = 0), `u` = clamp((KP << gain_boost[1:0]) * e >> 8) when mode = 3, and clamp(KP * e >> 8) for modes 1 and 2, for both loops. | 0 errors |
| REQ-cv_cc-07 | `run` falling sets `u` = 0, `cc_active` = 0, `ss_done` = 0 in the next clk, and clears vref and both integrators. The next `run` rising restarts the soft start from vref = 0. | 0 violations |

## Implementation constraints (review and area, not black-box tests)
- One bit-serial (shift-add) MAC shared by both loops and all four products. No parallel multipliers (no `*` on signals) in rtl/src (root CLAUDE.md). Registers no wider than listed above.
- No D term (hil/model/README.md E3: not needed, harmful on CC).

## Out of scope
- Mapping u to leg duties and the mode decision (mode_fsm).
- Open-loop duty (DUTY_BUCK/DUTY_BOOST, handled in mode_fsm).
- The VSET clamp (regfile REQ-11) and limit checks (protect).

## Answered questions (Blake, 2026-11-17: all as proposed)
- Q1: clamp = 2 * INT_LIMIT (no regmap change).
- Q2: GAIN_BOOST shifts for boost; bb uses the buck gains (16, 8). Confirm with a model run (E1 in bb, KP 16).
- Q3 to Q5: as proposed.

### Original questions
- Q1 (needs Blake). INT_LIMIT is 12 bits (max 4095), but the integrator must reach about 7000 u-LSB, since boost runs at u up to 6950 (model `int_limit` 7000). Proposed: clamp = 2 * INT_LIMIT (2-LSB steps, range 0 to 8190), so INT_LIMIT = 3500 reproduces the model. The alternative is widening INT_LIMIT to 13 bits in regmap.yaml, which is a regmap change and needs a human.
- Q2 (needs Blake). Gain scheduling with the regmap as it stands: one KP/KI set per loop for buck and buck-boost, and GAIN_BOOST as two shifts for boost. The model's tuned gains are buck (16, 8), bb (8, 8) and boost (32, 4). This encoding gives boost = (16<<1, 8>>1) = (32, 4) exactly, but forces bb to use the buck gains (16, 8) instead of (8, 8). Is bb at (16, 8) acceptable? It needs a model run (E1 in bb with KP 16). The alternative is adding registers.
- Q3. Proposed: U_MAX is a generic (7000), not a register, so it's right only for PWM_PERIOD = 250. mode_fsm still clamps d2 at 0.75 for any period, so a wrong U_MAX costs only some anti-windup headroom.
- Q4. Proposed: `run` includes "no fault latched", so a fault resets the loop and the next enable soft-starts from 0. This avoids winding up while the gates are held off.
- Q5. Proposed: the CC loop reuses the CV arithmetic and GAIN_BOOST; CC gains get tuned separately (hil/model/README.md finding 3), with no structural change.
