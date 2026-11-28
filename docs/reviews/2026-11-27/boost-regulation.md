# Firmware-rate boost regulation

A simulated host using the reference controller, capped Q1 mapping and both SPI links can meet the proposed 2.2 V load-step dip, 5 ms settling and ±117 mV terminal mean targets in the nominal 5 V to 15 V boost case at both host rates. The original gains missed both transient targets. A small increase in load-current feedforward beyond the setting below creates enough rebound to cross an example protection threshold. The host profile is experimental.

## Profile and measured response

The fixture runs the actual digital core and FPGA plant at 50 MHz. Its 12-bit external ADC models 16.5 V and 4 A full scale. The plant has 22 µH, 47 µF, 30 mΩ winding resistance and 10 mΩ capacitor ESR. A resistive load step changes nominal output current from 0.09 A to 0.81 A at 30 ms. Each MCU update reads voltage and current over SPI, runs the fixed-point reference loop, and writes both duties over SPI. K=10 means 20 kHz and K=20 means 10 kHz. Both cases subsequently exercise a return to buck.

The trial changes the **boost voltage** coefficients to KP=12 and KI=4 (unscaled), keeps KD=0 and adds 175 duty-command units per amp from EXT_I. A rising load increases the requested conversion ratio immediately, while the integral term removes steady error. At a 250-clock PWM period, 175 units of 1/16 clock are 4.375 percentage points of duty per amp. The trim enters the CV branch before min(CV, CC), limiting and anti-windup. It leaves the silicon watchdog configuration and both hardware gate interlocks intact. The multiplier was selected empirically for this fixture. Existing controller calls default to zero trim.

The 50 MHz plant output supplies the extrema. The terminal mean covers the last 16 PWM periods before the input transition. Settling is the end of the final PWM period whose mean falls outside 15 V ±2% during the 20 ms boost observation. The 2% band matches the model's operating-point criterion; it differs from the ±117 mV terminal-mean target. Peaks are included so increased rebound remains visible.

| Test profile | K | Terminal mean | Load dip | Settling | Startup peak | Post-step peak |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Baseline KP32/KI4, no trim | 10 | 15.035 V | 2.448 V | 7.840 ms | 15.030 V | 15.355 V |
| Baseline KP32/KI4, no trim | 20 | 15.016 V | 2.505 V | ≥20 ms | 15.030 V | 16.324 V |
| KP12/KI4, 175 units/A | 10 | 15.015 V | 1.832 V | 2.250 ms | 15.030 V | 15.705 V |
| KP12/KI4, 175 units/A | 20 | 15.033 V | 2.151 V | 2.260 ms | 15.030 V | 15.894 V |

For comparability the four rows above use the reset OVP limit, which cannot trip before ADC saturation. At 210 units/A the 10 kHz case peaked at 16.293 V. At 235 units/A the plant reached 16.631 V and exceeded the external ADC's full scale. Neither is a suitable general-purpose default.

## With the hardware protection enabled

A second run writes OVP_LIM = 0xF70 over SPI before enabling. The effective limit is 0xF7F, so the first over-limit code is 3968 (15.984375 V at the ideal 16.5 V range). This is a reachable test threshold. The board OVP setting and divider tolerances still need an owner decision.

With 175 units/A both rates remained enabled through boost startup and the 30 ms load increase. At 50 ms the fixture starts slewing the input from 5 V to 20 V, requests 12 V and changes the load conductance for the final buck operating point. At **50.431 ms both runs had shut down with STATUS = 0x0002 (OVP)**, host update 1008 at K=10 and 504 at K=20. With 210 units/A, K=20 already shut down with the same OVP bit at 30.531 ms, just after the load step. The ordinary watchdog and plant overlap checks stayed in the signal path. A settled-voltage pass with the default OVP could not distinguish these cases.

The 175 setting is a candidate for further **boost load-step** testing. It fails the complete protected transition. Resolve how firmware and the input PD controller coordinate setpoint ramp, load and line changes; measure and inspect the voltage peak on separately varied transitions. Keep the OVP enabled during qualification.

## Reproduction

From the repository root, set GHDL and VERILATOR if those binaries are outside PATH and select a Python with NumPy. Use the boost-loop build, then run the qualification. The baseline qualification exits nonzero when a proposed target is missed. The protected repetitions below also exit nonzero when the controller shuts down. Use one cadence per protected reproduction to observe both faults.

```sh
OUT=/tmp/boost-build bash hil/model/tests/boost_loop/run.sh
python3 hil/model/qualify_boost.py /tmp/boost-build/obj/Vtb_boost_loop
python3 hil/model/qualify_boost.py /tmp/boost-build/obj/Vtb_boost_loop \
  --kp 12 --ki 4 --load-feedforward 175
python3 hil/model/qualify_boost.py /tmp/boost-build/obj/Vtb_boost_loop \
  --kp 12 --ki 4 --load-feedforward 175 --ovp-write 0xf70 --cadence 10
python3 hil/model/qualify_boost.py /tmp/boost-build/obj/Vtb_boost_loop \
  --kp 12 --ki 4 --load-feedforward 175 --ovp-write 0xf70 --cadence 20
python3 hil/model/tests/test_cv_trim.py
```

## Before selecting board firmware settings

The slow-rate nominal dip margin is 49 mV. The fixture uses ideal sensing and deterministic timed host transactions. Board acceptance still requires the measured divider transfer, ADC current and voltage offsets, actual external-ADC latency, gate-driver timing, minimum capacitance and firmware computation latency/jitter. Repeat rising and falling load steps and CV/CC crossover in the operating modes at those corners. Preserve a reachable hardware OVP threshold with adequate margin for normal excursions and measurement errors.
