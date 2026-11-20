# Contract: cv_cc

> **Removed from silicon 2026-11-20 (D-20261120-area-cuts-round2, firmware loop).** Not instantiated in core_top; the RTL is deleted from rtl/src on rtl/resize-2x2 and kept in history (branch rtl/cvcc-modefsm) for rev B. Firmware now does what this block did.

Status: **draft** (agent, Opus 5.5, 2026-11-17; revised 2026-11-18 for D-20261118-area-cuts). Needs Blake's approval.
Machine-readable copy: `cv_cc.yaml`. Reference behaviour: hil/model/psumodel/controller.py (`CvCcController.step`) with its CC loop disabled as described under "Equivalent model setup"; formats from hil/model/psumodel/params.py (`Format`).
Sources: D-20261118-area-cuts (CV-only silicon, CC in firmware: the authority for this revision); docs/plan/plan-revA.md (PI loop, anti-windup, soft start, bit-serial MAC; D term only if needed: it isn't, per hil/model/README.md E3); docs/architecture.md "Control loops"; D-20261117-vset-clamp; regmap VSET, KP_V, KI_V, GAIN_BOOST, INT_LIMIT, SS_RATE, STATUS.ss_done.

The block name stays `cv_cc` so the file list and instance names don't change, but since 11-18 it holds one loop: an integer PI loop on `adc_v`, computed once per fresh ADC pair on a bit-serial MAC (KP*e, then KI*e). The CV reference ramps to VSET at SS_RATE. There is no CC loop, no min-select, no crossover tracking and no `cc_active`. Constant current is a firmware feature: it reads ADC_I / EXT_I and lowers VSET. Digital OCP on ADC_I stays in protect.

## Interface
| Port | Dir | Width | Description |
|---|---|---|---|
| clk, rst_n | in | 1 each | |
| run | in | 1 | enabled AND CTRL.loop_en AND no fault latched (core_top). 0 = hold the reset state |
| pair_valid | in | 1 | From adc_sel: start one update |
| adc_v | in | 12 | Loop Vout code, unsigned |
| vset | in | 12 | Applied VSET (already min(VSET, OVP_LIM), REQ-regfile-11) |
| kp_v, ki_v | in | 8 each | KP_V.gain, KI_V.gain, unsigned |
| gain_boost | in | 8 | GAIN_BOOST.scale: [1:0] = KP left shift, [5:4] = KI right shift, in boost mode only. Other bits ignored |
| int_limit | in | 12 | INT_LIMIT.limit; integrator clamp = 2 * int_limit (u-LSB) |
| ss_rate | in | 8 | SS_RATE.step, codes per update |
| mode | in | 2 | mode_cur from mode_fsm (1 buck, 2 buck-boost, 3 boost), sampled at `pair_valid` |
| u | out | 13 | Controller output, unsigned, in 1/16 clk counts (the DUTY 10.4 unit), 0 .. U_MAX |
| u_valid | out | 1 | One-clk strobe: `u` and `ss_done` updated |
| ss_done | out | 1 | STATUS.ss_done: vref = vset |

Removed on 11-18: `adc_i`, `iset`, `kp_i`, `ki_i`, `cc_active`.

Generics: `U_MAX` = 7000 (with d2 = u - F, F = 4000 at period 250, this gives D2 = 0.75 in boost); `MAC_MAX` = 100 clk (params.Controller.compute_clks).

## Arithmetic (one update; integers, `>>` is an arithmetic shift with floor)
1. Soft start: if vref < vset then vref = min(vset, vref + ss_rate); if vref > vset then vref = max(vset, vref - ss_rate).
2. Gains for this update: if mode = 3 (boost), KP' = KP_V << gain_boost[1:0] and KI' = KI_V >> gain_boost[5:4]. Otherwise KP' = KP_V and KI' = KI_V.
3. Error (13-bit signed): e = vref - adc_v.
4. MAC pass 1: p = (KP' * e) >> 8. i = acc >> 12. u_raw = p + i. acc is signed with 12 fraction bits, clamped to +-(L << 12) with L = 2 * int_limit.
5. u = clamp(u_raw, 0, U_MAX).
6. MAC pass 2 (anti-windup): acc = clamp(acc + KI' * e, +-(L << 12)), skipped when (u_raw >= U_MAX and e > 0) or (u_raw <= 0 and e < 0). The skip uses u_raw from pass 1, so the KI product may be computed before or after the decision.

### Equivalent model setup (for REQ-02)
The model still has its CC loop. It is disabled for equivalence by making the CC output always lose the min-select:
- `Format(kp_shift=8, ki_shift=12, kd=0, int_limit=2*INT_LIMIT, u_max=U_MAX)`.
- `v_gains` for buck and bb are the register values (KP_V, KI_V); for boost, the shifted values from step 2.
- `i_gains` = `Gains(kp=1<<16, ki=0, kd=0)` for every mode, `iset` = 4095 (ISET at max), and `step(adc_v, 0, mode)` (i_code = 0). Then ei = 4095 and the CC output is at least (65536 * 4095) >> 8 = 1048320 plus the tracked integral (>= 0), far above the largest possible CV output (about 41k u-LSB for KP' = 2040, e = 4095, L = 8190). So `cc_active` is always False, CV always integrates, and the model's `u` and `ss_done` are the CV-only result.
- ISET at max with the register-width KP_I alone is not enough: with KP_I = 0 the tracked CC integral equals the previous `u`, and the CC loop wins whenever the CV output rises above it. Hence the large model-only KP_I.
- `ss_rate` = SS_RATE, and `step` is called once per `pair_valid`.

- Clock/reset: while `rst_n` = 0 or `run` = 0, the outputs are `u` = 0 and `ss_done` = 0. Internally, vref = 0 and acc = 0. No `u_valid` is issued.
- Latency: `u_valid` comes <= MAC_MAX clk after `pair_valid`. With sample_point 125, period 250 and the ext ADC frame (spi_master), `u` is ready about 425 clk after the sampled period starts. dpwm applies it at the next period start: a 2-period delay, as tuned in the model.
- Widths implied: acc 26 bits signed; vref 12 bits; u_raw 17 bits signed. No internal overflow for any input in range.

## Requirements
| ID | Requirement | Limit |
|---|---|---|
| REQ-cv_cc-01 | While `run` = 1, each `pair_valid` gives exactly one `u_valid`, <= MAC_MAX clk later. There is no `u_valid` without `pair_valid`. `u` and `ss_done` change only on the `u_valid` clk. | <= 100 clk; 0 extra or missing |
| REQ-cv_cc-02 | `u` and `ss_done` match the equivalent model setup above, update for update. Tested with 20 runs of 2000 updates, each with random register values, modes and ADC codes, including runs that saturate at 0 and U_MAX and change VSET during a run. | 0 mismatches |
| REQ-cv_cc-03 | Anti-windup. Setup: KP_V = 0, KI_V*e >= 4096 constant. `u` rises and then holds at min(U_MAX, 2*INT_LIMIT). After e changes sign, `u` falls below that level within 2 updates, for any time spent saturated (tested 10 to 10000 updates). | <= 2 updates |
| REQ-cv_cc-05 | Soft start. After `run` rises with vset = V and ss_rate = R > 0, `ss_done` first reads 1 on update ceil(V/R), and vref never steps by more than R per update (seen as `u` in a P-only test with KI_V = 0). SS_RATE = 0 freezes vref. | +-0 updates |
| REQ-cv_cc-06 | Gain scheduling. In a P-only test (KI_V = 0), `u` = clamp((KP_V << gain_boost[1:0]) * e >> 8) when mode = 3, and clamp(KP_V * e >> 8) for modes 1 and 2. | 0 errors |
| REQ-cv_cc-07 | `run` falling sets `u` = 0 and `ss_done` = 0 in the next clk, and clears vref and the integrator. The next `run` rising restarts the soft start from vref = 0. | 0 violations |

REQ-cv_cc-04 (bumpless CV/CC crossover) was removed on 11-18 with the CC loop. The other IDs keep their numbers.

## Implementation constraints (review and area, not black-box tests)
- One bit-serial (shift-add) MAC, used twice per update (KP'*e, then KI'*e). No parallel multipliers (no `*` on signals) in rtl/src (root CLAUDE.md). Registers no wider than listed above.
- No D term (hil/model/README.md E3).

## Out of scope
- Constant current (firmware, D-20261118-area-cuts). Digital OCP (protect).
- Mapping u to leg duties and the mode decision (mode_fsm).
- Open-loop duty (DUTY_BUCK/DUTY_BOOST, handled in mode_fsm).
- The VSET clamp (regfile REQ-11) and limit checks (protect).

## Questions (2026-11-18)
- Q6 (proposed). The block keeps the name `cv_cc` (file and instance names unchanged). Rename to `cv_loop` later if wanted; it is a pure rename.
- Q7 (model owner). The model's controller should grow a CV-only mode (D-20261118-area-cuts "Contracts to update"). Until then REQ-02 uses the CC-disable setup above. When the model changes, this setup becomes a plain call and REQ-02's meaning doesn't change.

## Answered questions (Blake, 2026-11-17: all as proposed)
- Q1: clamp = 2 * INT_LIMIT (no regmap change).
- Q2: GAIN_BOOST shifts for boost; bb uses the buck gains (16, 8). Confirm with a model run (E1 in bb, KP 16).
- Q3: U_MAX is a generic (7000), not a register. Q4: `run` includes "no fault latched". Q5 (CC gains): moot since 11-18 (no CC loop).
