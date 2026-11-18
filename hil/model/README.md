# Python reference model

Cycle-accurate reference for the controller core (issue #4, plan-revA 11-01 gate). The HIL plant RTL, the golden vectors and the regmap widths are seeded from it.

| File | What it models |
|---|---|
| `psumodel/plant.py` | Switched 4-switch buck-boost: L, C, ESR, DCR, body diodes in dead time. Exact matrix exponential per constant-switch interval |
| `psumodel/dpwm.py` | DPWM counter, dead time, 4-bit dither (bit-reversed spread), mode FSM with hysteresis, integer u -> (D1, D2) mapping (mode_fsm contract) |
| `psumodel/adc.py` | SAR / external ADC: bits, full scale, offset, gain error, noise; codes left-aligned to 12 bits |
| `psumodel/controller.py` | Integer PI(D) controller. Default `Controller.cv_only = True`: the CV-only loop of the cv_cc contract (D-20261118-area-cuts), with soft start and anti-windup. `cv_only = False` is the legacy CV + CC pair with min-select and tracking, kept only for E4's comparison row. Register view (`mode_gains`, `int_clamp`) |
| `psumodel/firmware.py` | Firmware constant current: polls the external ADC every N periods and lowers VSET (`FirmwareCc`, `Scenario.firmware`) |
| `psumodel/sim.py` | Closed loop, one PWM period per step: sample instants, conversion + MAC latency, shadow update at the period boundary |
| `psumodel/design.py` | Operating points, metrics, simulation-based gain tuner |
| `psumodel/gains.py` | Baseline gains from the tuner |
| `first_numbers.py` | Experiments E1-E6 (E4 = firmware CC) -> `reports/first-numbers.md` + `.json` (40 s; `--tune` re-runs the gain search, +2 min) |
| `tests/test_model.py` | Self-test (sim point `hil.model.selftest`, quick set) |

```
python3 hil/model/first_numbers.py          # regenerate the report
python3 hil/model/tests/test_model.py       # self-test
```

## First numbers (2026-10-28), answers to plan-revA "HIL must answer"

Re-run 2026-11-17 with the accepted mode_fsm/cv_cc deviations (finding 4), and 2026-11-18 with the CV-only controller (finding 5). The numbers below are from the 11-18 run.

Model limits: synchronous CCM only, ideal sense front end, instantaneous ADC sampling, losses limited to DCR and dead-time diode drops. Planning numbers; HIL confirms them.

| Question | Answer from the model | Evidence |
|---|---|---|
| Minimum SAR bits | **7 bits with dither** in all three modes; 6 bits fails in boost. 8 bits (tt06-sar) gives a limit cycle under 1 LSB after settling (19-50 mV, last 1.5 ms of the run). E1's pre-step column reads up to 109 mV in bb because the bb soft start is still converging at 20 ms | E1 |
| Is dither needed? | **Yes at 8 bits.** Buck limit cycle drops from 318 mV to 44 mV with 4-bit dither. At 10-12 bits dither slightly *adds* ripple (the 16-period pattern is visible), so `dither_en` stays a register bit | E1 |
| Maximum latency | Stable at 1, 2 and 3 periods of delay in all modes. The limit cycle grows 2-8x at 3 periods, so keep sample + 2 conversions + MAC inside one period (baseline: count 125 + 26 + 100 = 2-period delay) | E2 |
| Boost stability | Stable with a low integral gain (KP 32, KI 4); settles in ~3.9 ms after a 10 -> 90 % step (3.4 ms before Q1 was capped at period - 1, finding 4). Crossover stays well under the ~13 kHz RHP zero | E1, E2 |
| D term? | **Not in silicon** (area, cv_cc contract). With the CV-only loop a D term helps more than the 10-28 run showed: dip 1.66 -> 1.10 V and settle 1.27 -> 0.38 ms at (64, 16, 255), and every row is stable. The 10-28 result "larger D destabilizes" came from the CC loop winning the min-select, not from the CV loop (finding 5) | E3 |
| Fixed-point widths | 8-bit KP (/2^8) and KI (/2^12) fit with headroom (max used KP 32, KI 8). u = 13 bits (max 6950; with d2 = u - F that is D2 0.7375, finding 4). Integrator accumulator 26 bits (14-bit integer + 12 fraction) is the widest register; a narrower KI fraction is worth trying before the 11-14 freeze | E6 |
| Constant current | **Firmware CC holds the limit but takes milliseconds to react.** Polling the ext ADC every 10 periods, the "ratio" law holds 2.03 A against a 2.0 A limit (13 mA p-p) with no undershoot. After a 1 -> 4 A overload, the current is within 10 % of the limit in 5.3 ms. That time is the CV loop's own large-signal settling (5.2 ms for an instant VSET write), not the poll rate (5.3/5.3/5.4 ms at polls of 5/10/20). The removed silicon CC took 2.9 ms. The current peaks at 4.4 A either way, so the hardware OCP and a digital OCP_LIM above the transient are required | E4 |
| Load-step dip | 1.4-2.1 V for a 2.4 A step at every mode (boost 2.1 V), set by the 47 uF output cap and the loop delay, not by the controller structure. A larger Cout on the power board is the lever | E1, E3 |

## Found while modelling (need a decision)

1. **Sense full scale = max Vout makes OVP blind and winds up the loop.** With VSET 15 V and a 15 V full-scale 8-bit sense, the top code is 14.94 V. The error never reaches zero, and over 100 ms the output climbs to 18.1 V at max duty. The digital OVP limit can't see it either (same saturated code). With 16.5 V full scale it regulates at 15.00 V. Options: sense full scale ~16.5-18 V (power-system.md), plus clamping VSET <= OVP_LIM < max code in RTL.
2. **Vin changes are tracked slowly.** A 0.5 V/ms Vin ramp (20 -> 5 -> 20 V) gives up to 3.4 V of output error; the integral-dominated loop is too slow for line steps. USB-PD contract changes slew faster than this. Options: firmware disables or lowers the output during a contract change, gain scheduling or feedforward on Vin (needs a Vin reading), or accept it for the demo.
3. **ISET normalization.** Moot since 11-18: there is no silicon CC loop (D-20261118-area-cuts).
4. **Accepted mode_fsm/cv_cc deviations (2026-11-17), re-run of E1.** The model now follows the drafts exactly: d1 <= F - 16 in every mode, boost d2 = u - F, MODE_HYST 25/50 counts with HYST 40 u-LSB, integrator clamp 2 * INT_LIMIT (3500), one KP/KI pair plus GAIN_BOOST 0x11, so bb runs at the buck gains.
   - **bb at (16, 8) is stable** at every SAR width, with and without dither. Against (8, 8): dip 1.45 vs 1.36 V, peak 1.50 vs 1.52 V, settle 0.99 vs 0.77 ms (8 bits, dither). The limit cycle after settling is the same (19-31 mV vs 12-27 mV). The pre-step lc_pp/sse columns for bb mostly measure the soft start, which is still converging at 20 ms for both gain sets.
   - **bb/boost boundary step.** The ideal ratio steps by -1.6 % at T2 (-1.8 % bb -> boost at T2 + HYST, +1.5 % boost -> bb at T2 - HYST): about 0.2 V at 12 V out. In closed loop on a slow Vin ramp (12 -> 9.5 -> 12 V at 0.06 V/ms, 12 V / 2 A) Vout moves -0.19 V at bb -> boost and +0.20 V at boost -> bb, peaking 23 periods after the change. Both steps push u away from the boundary, so there is no chatter. The old continuity offset was ideal-continuous, but the plant jumped +0.57 V / -0.58 V there, because old boost (d1 = 100 %) dropped the buck-leg dead time that bb has. So the real step is smaller now. It does have the same sign as the slow line-tracking error (finding 2), so the worst error on that ramp grows from 0.42 to 0.59 V.
   - **Cost of the Q1 cap in boost.** Turning Q1 off every period brings back both buck-leg dead times (body-diode conduction, about 4 % of the period). E1 boost at 8 bits with dither: dip 1.80 -> 2.10 V, peak 1.71 -> 2.09 V, settle 3.37 -> 3.94 ms. Still stable, and the settled limit cycle is lower (28 vs 62 mV). The integer d2 = u - F alone changes almost nothing (dip 1.84 vs 1.81 V, isolated in a scratch run). No GAIN_BOOST setting gets the old dip back: KI >> 1 is the only stable KI, and KP 16/32/64 give dips of 2.23/2.10/1.91 V with settles of 3.2/3.9/5.5 ms.
   - **U_MAX.** With d2 = u - F, U_MAX = 6950 caps boost D2 at 0.7375, not 0.75 (M 3.79 instead of 4 ideal). 7000 would restore 0.75. E1 boost peaks at u = 6841, so this costs only headroom at 5 -> 15 V. The cv_cc draft still says "6950 = D2 0.75".
5. **CV-only controller (2026-11-18, D-20261118-area-cuts).** `Controller.cv_only` defaults to True and follows the revised cv_cc contract. The self-test checks it against the contract's "equivalent model setup" (legacy model, i_gains kp = 1 << 16, ISET 4095, i_code 0), update for update, on 20 random runs. REQ-cv_cc-02 can therefore call the CV-only path directly and keep its meaning.
   - **E1, E2 and E5 are unchanged** to the last digit: with ISET 3 A the CC loop never won in those runs. The re-run tuner (`--tune`, CV-only) picks the same buck gains (16, 8). Its bb (8, 8) and boost (16, 4) picks are within a few % of the cost of the register-form (16, 8) and (32, 4), so the baseline stays.
   - **E3 changed.** The 10-28 instability with large KD came from the CC loop: the D kick raised the CV output above the tracked CC output, so CC won the min-select and cut the duty. With CV-only, every E3 row is stable, and (64, 16, 255) cuts the dip from 1.66 to 1.10 V. A D term is still out (area). If Cout can't grow, though, it is the option with the biggest effect.
   - **E4 is firmware CC** (psumodel/firmware.py). Firmware reads the external 12-bit ADC (the EXT_V/EXT_I pair, 2 periods old) every `poll` periods and writes VSET 3 periods later. Test case: buck, 20 V in, VSET 12 V, limit 2 A, load 12 -> 3 ohm (4 A in CV).
     - "ratio" law (default): over the limit, VSET = min(VSET, v * ILIM / i), using the measured v. Under the limit, a slow integral brings VSET back up to the user's value. It holds 2.03 A (13 mA p-p) with no current undershoot and settles within 10 % in 5.3 ms. A milder 2 -> 3 A overload settles in 3.6 ms at 2.02 A.
     - "int" law (an integrator on VSET): reaches 10 % faster (2.25 ms at poll 10) because it winds VSET to 0 while the CV loop is still slewing. The current then undershoots to 1.3-1.6 A, and at poll 5 it rings (0.6 A p-p).
     - **The bottleneck is the CV loop, not the firmware.** After an instant VSET write to 6 V, the output takes 5.2 ms to settle within 10 % (KI 8 is slow for large signals). Changing the poll between 5, 10 and 20 periods moves the reaction time by less than 0.15 ms. Faster CC needs a faster CV loop (a higher KI, or firmware raising KP_V/KI_V while in CC), not a faster host.
     - **OCP interplay.** During the overload the current reaches 4.4 A for about 1 ms and stays above 2.2 A for 2-5 ms. The ext ADC full scale is 3 A, so ADC_I saturates. If the digital OCP_LIM is below the saturated code, protect trips on every overload before firmware CC can act. Firmware CC therefore needs OCP_LIM at or near full scale, with the pin OCP (ui[4]) as the real current protection. power-system.md and the firmware notes should say so.
