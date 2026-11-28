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

With 175 units/A both rates remained enabled through boost startup and the 30 ms load increase. At 50 ms the fixture begins a 10 ms slew from 5 V to 20 V, requests 12 V and switches to the final buck load (conductance 2.7/12 S). All three changes contribute to this scenario. The following times use the simulator clock from reset. The event is the **physical fault_n falling edge**, followed by a 2 ms observation after the host detects shutdown. Each trip set only STATUS bit 1 (OVP).

| CV trim | K | Event | Fault time | Vout at fault | Peak after shutdown |
| --- | ---: | --- | ---: | ---: | ---: |
| 175 units/A | 10 | Return transition | 50.391690 ms | 16.356 V | 18.107 V |
| 175 units/A | 20 | Return transition | 50.406690 ms | 16.407 V | 18.136 V |
| 210 units/A | 20 | Boost load step | 30.501690 ms | 16.081 V | 16.196 V |

The host observed the return shutdown at updates 1008 and 504. The 210-unit positive control tripped at update 305. Both examples show why an unreachable reset threshold masks excursions. Gate shutdown stops active switching; the simulated output continues to rise briefly. These are fixed-point plant voltages. A physical prototype needs independent measurements of gate-driver delay, inductive current and output voltage, including behavior after shutdown.

**Interrupted return comparison.** The test host uses the known source-change schedule. Immediately before the slew it clears CTRL.enable and both duties through SPI, keeps the gates disabled for the 10 ms slew, resets its PI state and mapping, then performs a fresh unlock, enable and soft start to 12 V. This option uses the existing register interface. It supplies no Vin measurement or PD handshake. With the same 0xF70 OVP the minimum output during the interruption was 0.00024 V at both rates. The final 12 V mean was 11.996 V at both rates, and STATUS stayed zero. While protection was active the prior boost load step gave 1.823/2.150 V dips, 1.660/1.695 ms settling, 14.985/14.989 V terminal means and 15.691/15.911 V peaks (K=10/20). The interruption is only appropriate for an application that can drop its output. Continuous regulation through this transition remains unresolved.

## Reproduction

From the repository root, set GHDL and VERILATOR if those binaries are outside PATH and select a Python with NumPy. Use the boost-loop build, then run the qualification. The baseline qualification exits nonzero when a proposed target is missed. The expected-fault controls pass only when the selected phase ends with exactly an OVP fault. Omitting the expectation makes a shutdown fail qualification.

```sh
OUT=/tmp/boost-build bash hil/model/tests/boost_loop/run.sh
python3 hil/model/qualify_boost.py /tmp/boost-build/obj/Vtb_boost_loop
python3 hil/model/qualify_boost.py /tmp/boost-build/obj/Vtb_boost_loop \
  --kp 12 --ki 4 --load-feedforward 175
python3 hil/model/qualify_boost.py /tmp/boost-build/obj/Vtb_boost_loop \
  --kp 12 --ki 4 --load-feedforward 175 --ovp-write 0xf70 --expect-ovp return
python3 hil/model/qualify_boost.py /tmp/boost-build/obj/Vtb_boost_loop \
  --kp 12 --ki 4 --load-feedforward 210 --ovp-write 0xf70 --cadence 20 --expect-ovp load
python3 hil/model/qualify_boost.py /tmp/boost-build/obj/Vtb_boost_loop \
  --kp 12 --ki 4 --load-feedforward 175 --ovp-write 0xf70 --pause-line
python3 hil/model/tests/test_cv_trim.py
```

## Before selecting board firmware settings

The slow-rate nominal dip margin is 49 mV. The fixture uses ideal sensing and deterministic timed host transactions. Board acceptance still requires the measured divider transfer, ADC current and voltage offsets, actual external-ADC latency, gate-driver timing, minimum capacitance and firmware computation latency/jitter. Repeat rising and falling load steps and CV/CC crossover in the operating modes at those corners. Preserve a reachable hardware OVP threshold with adequate margin for normal excursions and measurement errors.
