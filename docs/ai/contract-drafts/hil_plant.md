# Contract: hil_plant

Status: draft (agents may start on it, per Blake 2026-10-29; Blake reviews it together with the results). After approval, a change needs a decision record.
Machine-readable copy: `hil_plant.yaml` (same interface and REQ ids).
Sources: docs/plan/plan-revA.md "Pre-tapeout verification: FPGA HIL"; docs/power-system.md Part 1; docs/architecture.md (Q1..Q4 pin map); reference model hil/model/psumodel/plant.py.

FPGA-only (never taped out), so multipliers and wide registers are allowed.

## What it is
A real-time model of the 4-switch buck-boost power stage that runs on the SCU35, with the gate signals as inputs and the inductor current and output voltage as outputs. It runs at 50 MHz, the same clock as the controller.

Circuit: Vin -> Q1 (buck high side) / Q2 (buck low side) -> node A -> L (series R `r_l`) -> node B -> Q4 (boost high side) to the output cap C (ESR `esr`), or Q3 (boost low side) to ground. Load = conductance `g_load` in parallel with a current sink `i_load`. Each switch has a body diode with drop `v_d`, which conducts while both switches of its leg are off (dead time): buck leg node A = -v_d when iL > 0, Vin + v_d when iL < 0; boost leg node B = vC + v_d (Q4 diode) when iL > 0, -v_d (Q3 diode) when iL < 0.

## Interface
Entity `buckboost_plant`, file `hil/plant_rtl/buckboost_plant.vhd`, VHDL-2008, library work. All signed values are two's complement.

| Port | Dir | Width | Description (units, LSB) |
|---|---|---|---|
| clk | in | 1 | 50 MHz; one plant time step per clock (dt = 20 ns) |
| rst | in | 1 | Synchronous, active high: clears the state and both sticky flags |
| run | in | 1 | 1 = integrate; 0 = freeze the state (time stops) |
| q | in | 4 (4 downto 1) | Gates: q(1) Q1 buck HS, q(2) Q2 buck LS, q(3) Q3 boost LS, q(4) Q4 boost HS. 1 = on |
| vin | in | 27 signed | Input voltage, V, 2^-20 |
| v_d | in | 27 signed | Body diode drop, V, 2^-20 |
| k_l | in | 18 signed | dt/L, A per V per clock, 2^-24 (L = 22 uH -> 15252) |
| k_c | in | 18 signed | dt/C, V per A per clock, 2^-24 (C = 47 uF -> 7139) |
| r_l | in | 18 signed | Series resistance (inductor DCR + switch Rds_on), ohm, 2^-16 |
| esr | in | 18 signed | Output cap ESR, ohm, 2^-16 |
| g_load | in | 27 signed | Load conductance 1/R, S, 2^-20 (0 = no resistive load) |
| i_load | in | 27 signed | Load current sink, A, 2^-20 |
| il | out | 27 signed | Inductor current, A, 2^-20 (positive from node A to node B) |
| vc | out | 27 signed | Cap voltage, V, 2^-20 |
| vout | out | 27 signed | Output voltage including the ESR drop: vc + esr * i_cap, V, 2^-20 |
| iout | out | 27 signed | Load current: vc * g_load + i_load (i_load only while vc > 0), A, 2^-20 |
| shoot | out | 2 | Sticky: shoot(0) = Q1 and Q2 were on together, shoot(1) = Q3 and Q4 were on together |
| sat | out | 1 | Sticky: il or vc hit its range limit (+-64 A / +-64 V) |

- Reset: after rst, il = vc = 0 and shoot = "00", sat = '0'. Parameters are plain inputs (no reset).
- Latency: a value of q sampled on rising edge k first affects il and vc at rising edge k + 4. Parameter inputs are used with at most the same latency.
- Parameters may change at any time; the change takes effect within 4 clocks.

## Reference for accuracy checks
`hil/model/psumodel/plant.py` (`BuckBoostPlant`, exact matrix-exponential integration), driven by the same gate stream delayed by the contract latency, and with the parameter values the codes represent (decode the codes; don't use the rounded physical values). Leg states from q: buck leg ACTIVE = Q1 only, COMP = Q2 only, DEAD = neither; boost leg ACTIVE = Q3 only, COMP = Q4 only, DEAD = neither. The reference has no discontinuous conduction (both legs off), so REQ-07 uses the analytic answer instead.

Error bound used below: |il - il_ref| <= 50 mA + 2 % of |il_ref|, |vc - vc_ref| <= 50 mV + 0.5 % of |vc_ref|, at every sample, sampling at least 5 times per PWM period over at least 4 ms from the reset state. (50 mV is below one 8-bit SAR LSB, 58.6 mV.)

Default plant parameters: docs/power-system.md Part 1 (L 22 uH, C 47 uF, ESR 10 mOhm, r_l 30 mOhm, v_d 0.7 V). Gate streams: 200 kHz (250 clocks per period), dead time 5 clocks on each edge, e.g. from `psumodel.dpwm.period_segments`.

## Requirements
| ID | Requirement | Limit |
|---|---|---|
| REQ-hil_plant-01 | Buck, open loop from reset: Vin 20 V, buck-leg duty 0.6, Q4 held on, R = 6 ohm. il and vc track the reference. | error bound |
| REQ-hil_plant-02 | Boost, open loop: Vin 5 V, Q1 held on, boost-leg duty 0.5, R = 10 ohm. il and vc track the reference. | error bound |
| REQ-hil_plant-03 | Buck-boost, open loop: Vin 12 V, buck-leg duty 0.9, boost-leg duty 0.4, R = 12 ohm. il and vc track the reference. | error bound |
| REQ-hil_plant-04 | Reversing inductor current: buck, Vin 20 V, duty 0.3, no load (g_load = 0, i_load = 0), so il changes sign every period, including inside dead time. il and vc track the reference. | error bound |
| REQ-hil_plant-05 | Load steps: buck, Vin 15 V, duty 0.5, R = 10 ohm; at 2 ms i_load steps 0 -> 1.5 A, at 3 ms back to 0. il and vc track the reference (step times shifted by at most 4 clocks). | error bound |
| REQ-hil_plant-06 | Latency: from reset, vin = 10 V, q = Q1+Q4 sampled first on edge k: il and vc stay exactly 0 through edge k + 3 and il is nonzero (positive) after edge k + 4. | exactly 4 clocks |
| REQ-hil_plant-07 | Discontinuous conduction: run REQ-01 to 2 ms, then all gates off for 2 ms. il falls to 0 within 20 us, then reads exactly 0 (code 0) while the gates stay off and is never negative. After il reaches 0, vc follows vc0 * exp(-t / (R C)) within 20 mV + 1 %. | 20 us; exact 0; 20 mV + 1 % |
| REQ-hil_plant-08 | Shoot-through flags: Q1+Q2 on for 1 clock sets shoot(0); Q3+Q4 on for 1 clock sets shoot(1); each stays set until rst and is set only by its own leg. In REQ-01..05 and 07, shoot stays "00". | 1 clock; no false flags |
| REQ-hil_plant-09 | Saturation: vin = 60 V, Q1+Q3 held on (inductor across Vin). sat sets and il holds at its maximum (no wrap to negative) until rst. In REQ-01..05 and 07, sat stays '0'. | no wrap; no false flag |
| REQ-hil_plant-10 | Freeze: with run = 0, il and vc hold their exact values for any q and parameter changes; with run back at 1, integration continues from those values. | exact hold |
| REQ-hil_plant-11 | Reset: rst = 1 for one clock clears il, vc, shoot and sat, from any state. | 1 clock |
| REQ-hil_plant-12 | Output current: iout = vc * g_load + i_load within 1 mA + 0.1 %; with vc <= 0, i_load is not applied (from reset, all gates off, i_load = 1 A: vc stays >= -1 mV). | 1 mA + 0.1 %; -1 mV |
| REQ-hil_plant-13 | Output voltage: vout = vc + esr * i_cap within 2 mV, where i_cap = il - iout while Q4 or its diode conducts, else -iout. | 2 mV |

## Out of scope
- SAR and external ADC models, UART host, FPGA top level (separate contracts).
- Inductor saturation, switching losses, parasitic ringing, temperature.
- Timing closure on the SCU35 (checked by synthesis, not by this contract's testbench).

## Open questions (Blake)
1. Error bounds (50 mA + 2 %, 50 mV + 0.5 %) are a proposal. The aim is plant error well under one 8-bit SAR LSB, so the HIL can't flatter or penalise the ADC choice.
2. REQ-07 reads a "diode stops the current at zero" model. Is that enough for light-load start-up, or should the plant model the switch-node ringing?
