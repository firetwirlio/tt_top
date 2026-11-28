# Python reference model

Cycle-accurate reference for the controller core (issue #4, plan-revA 11-01 gate). The HIL plant RTL, the golden vectors and the regmap widths are seeded from it.

| File | What it models |
|---|---|
| `psumodel/plant.py` | Switched 4-switch buck-boost: L, C, ESR, DCR, body diodes in dead time. Exact matrix exponential per constant-switch interval |
| `psumodel/dpwm.py` | DPWM counter, dead time, 4-bit dither (bit-reversed spread), mode FSM with hysteresis, u -> (D1, D2) mapping |
| `psumodel/adc.py` | SAR / external ADC: bits, full scale, offset, gain error, noise; codes left-aligned to 12 bits |
| `psumodel/controller.py` | Integer CV + CC PI(D) loops, min-select, integrator tracking (bumpless), anti-windup, soft start |
| `psumodel/sim.py` | Closed loop, one PWM period per step: sample instants, conversion + MAC latency, shadow update at the period boundary |
| `psumodel/design.py` | Operating points, metrics, simulation-based gain tuner |
| `psumodel/gains.py` | Baseline gains from the tuner |
| `first_numbers.py` | Experiments E1-E6 -> `reports/first-numbers.md` + `.json` (40 s; `--tune` re-runs the gain search, +2 min) |
| `tests/test_model.py` | Self-test (sim point `hil.model.selftest`, quick set) |

```
python3 hil/model/first_numbers.py          # regenerate the report
python3 hil/model/tests/test_model.py       # self-test
```

In the dual-channel reference model, `Trace.vout` and `Trace.iout` are indexed by the carrier period of the physical observation. A current aperture after rollover pairs with the voltage captured at the start of its own frame. During startup the trace carries NaN for current until its first sample. The model reports `current_sample_lag_periods` and `delay_periods` in `Trace.meta`. A sample count outside the carrier period raises a configuration error because the DPWM produces no strobe. This schedule is a model of conversion and compute latency. Use the pin-level bench for serial ADC busy timing.

The switched plant tests each dead leg's body-diode bias at zero current, stops a conducting diode at its zero crossing to clock resolution and disconnects the constant-current load when capacitor voltage is nonpositive. The output ESR uses the current in the conducting output path.

## Firmware-loop reference

The round-three controller keeps the independent 271-clock watchdog at its reset setting.
The mapper caps Q1 at 95% in boost and adjusts Q3 so the ideal conversion ratio remains
continuous at the buck–boost boundary. Each active duty leaves an integer low interval even on the
round-up dither phase. The reference also respects the effective watchdog setting in
`Timing.wdog_max`. Derive that field from the value actually programmed into the chip when testing
a different watchdog limit.

The model retains its baseline 15 V sensing scale. The voltage setpoint is capped at a reachable
ADC code at or below the programmed overvoltage threshold, leaving at least one higher native
code for fault detection. Round-three hardware trips above `OVP_LIM | 0xF`. For an 8-bit, 15 V
sensor, the highest reachable code is 4080, the highest useful trip threshold is 4079 and the
maximum regulation target is 4064 (14.883 V). Set `Scenario.ovp_write` to use a lower programmed
limit. If omitted, the model assumes the highest usable trip threshold. A threshold that a
saturated ADC cannot exceed raises a configuration error. Real firmware must program the
threshold and calibrate its board input. This reference simulation does not implement the
external protection circuit.

Run the pin-connected regression from the repository root with GHDL, Verilator, a C++ compiler
and Python 3/NumPy available:

```sh
hil/model/tests/boost_loop/run.sh
```

The Python reference controller supplies both duty words over simulated host SPI. The core's
four gate outputs drive the FPGA plant, which feeds a simulated 12-bit external ADC back over
its serial pins. This bench uses a 16.5 V/4 A external sensor model to keep a 15 V target in
range. It runs at 20 and 10 kHz, enters boost from startup, applies a 10% to 90% load step and
returns to buck. The bench observes STATUS, Q1 high time and mean output at both operating
points. With the baseline gains at 20 and 10 kHz, the respective boost means were 15.019 and
15.020 V, and the return-to-buck means were 11.999 and 11.999 V. The longest Q1 interval was
233 clocks at either rate. The baseline 10% to 90% load dips were 2.448 V and 2.505 V. These
results apply to the simulated plant and ADC. The onboard divider and host latency require
measurements on the intended board.

## First numbers (2026-10-28), answers to plan-revA "HIL must answer"

Model limits: synchronous CCM only, ideal sense front end, instantaneous ADC sampling, losses limited to DCR and dead-time diode drops. Planning numbers; HIL confirms them.

| Question | Answer from the model | Evidence |
|---|---|---|
| Minimum SAR bits | **7 bits with dither** in all three modes; 6 bits fails in boost. 8 bits (tt06-sar) gives a limit cycle under 1 LSB (31-55 mV) in every mode | E1 |
| Is dither needed? | **Yes at 8 bits.** Buck limit cycle drops from 318 mV to 44 mV with 4-bit dither. At 10-12 bits dither slightly *adds* ripple (the 16-period pattern is visible), so `dither_en` stays a register bit | E1 |
| Maximum latency | Stable at 1, 2 and 3 periods of delay in all modes. The limit cycle grows 2-8x at 3 periods, so keep sample + 2 conversions + MAC inside one period (baseline: count 125 + 26 + 100 = 2-period delay) | E2 |
| Boost stability | Stable with a low integral gain (KP 32, KI 4); settles in ~3.4 ms after a 10 -> 90 % step. Crossover stays well under the ~13 kHz RHP zero | E1, E2 |
| D term? | **Not needed.** A small D on the CV loop speeds settling (1.27 -> 0.46 ms) but barely changes the dip (1.66 -> 1.59 V); larger D destabilizes. A D term on the CC loop is harmful: it reacts to the load-current step, wins the min-select and collapses the duty | E3 |
| Fixed-point widths | 8-bit KP (/2^8) and KI (/2^12) fit with headroom (max used KP 32, KI 8). u = 13 bits (max 6950 = D2 0.75). Integrator accumulator 26 bits (14-bit integer + 12 fraction) is the widest register; a narrower KI fraction is worth trying before the 11-14 freeze | E6 |
| CV -> CC crossover | Bumpless and CV recovers without overshoot. CC regulates 2.07 A against a 2.0 A limit, with 0.40 A peak-peak ripple using the CV gains (CC needs its own tuning). Current peaks at 4.0 A for the first ms after the overload: the board's hardware OCP is required | E4 |
| Load-step dip | 1.4-1.8 V for a 2.4 A step at every mode, set by the 47 uF output cap and the loop delay, not by the controller structure. A larger Cout on the power board is the lever | E1, E3 |

## Found while modelling (need a decision)

1. **Historical baseline, before the host setpoint ceiling above.** With VSET 15 V and a 15 V full-scale 8-bit sense, the top code is 14.94 V. The error never reaches zero, and over 100 ms the output climbs to 18.1 V at max duty. The digital OVP limit can't see it either (same saturated code). With 16.5 V full scale it regulates at 15.00 V. Options: sense full scale ~16.5-18 V (power-system.md), plus clamping VSET <= OVP_LIM < max code in RTL.
2. **Vin changes are tracked slowly.** A 0.5 V/ms Vin ramp (20 -> 5 -> 20 V) gives up to 3.4 V of output error; the integral-dominated loop is too slow for line steps. USB-PD contract changes slew faster than this. Options: firmware disables or lowers the output during a contract change, gain scheduling or feedforward on Vin (needs a Vin reading), or accept it for the demo.
3. **ISET normalization.** CC tuning reuses the CV gains for now. Tune it on its own before the 11-08 gate.
