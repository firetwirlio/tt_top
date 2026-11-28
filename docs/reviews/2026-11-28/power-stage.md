# Power-stage re-audit, November 28

**Five of 18 protected boost load-step cases shut down on overvoltage.** All five used 26.4 µH, 20% above nominal. At nominal 22 µH / 47 µF, the experimental profile passes the proposed rising-load criteria at both host rates. Removing the same load at 10 kHz trips overvoltage protection (OVP). A continuous input-source change produces a modeled peak above 18 V at both rates. These remain open under FW-05.

The experiments integrate the revised release branch `51a27df` with the changes proposed in PR #46. GHDL synthesized the real controller and FPGA plant. Verilator connected the four gate pins, both SPI links, external sample-valid strobe and fault output. The deterministic host uses the Python reference PI controller. The voltage and current transfer, MCU timing, inductor and capacitor on the board still need measurements.

## Changes and independent checks

| Audit item | Resolution and evidence |
| --- | --- |
| External ADC fixture | The old fixture ignored MOSI and sampled both channels on the first falling clock. The updated fixture decodes the physical address pins and samples voltage and current at falling SCLK edges 4 and 20. The apertures are 96 core clocks (1.92 µs) apart. Grounding ADC DIN makes the new test fail at 5.05 µs when it expects the current channel. |
| Host acquisition in the loop test | The prior two 3.24 µs SPI reads could straddle a 5 µs carrier. The host now starts after the external completion strobe, reads at 12.5 MHz, checks that no newer completion occurred, and compares both register values with that frame's two actual sample codes. Each missed update deadline is a test failure. |
| Plant reference | With 20 V input, a 12 V charged output, zero inductor current and all gates off, the old Python model created 4.847 A after 5 µs with an open load. The corrected model holds exactly zero, lets a resistive load discharge the capacitor, gates an empty capacitor's current sink, and includes the output diode's actual direction in the ESR term. The independent FPGA plant passed 26 checks over 1,332,141 clocks, including 100,000 gate-off clocks after current reached zero. Five FPGA harness scenarios passed 25 checks. |
| VER-02 | The model now associates voltage and current across carrier boundaries and preserves the conversion-to-duty latency. Tests cover counts 235, 236, 237, 249, coincident sample instants, two-period rollover and missing strobes. A sample count outside the period raises a configuration error. All 21 model tests passed. |
| PWR-01, PWR-02, PWR-03 and ADC-01 | The reference mapping visits boost and returns to buck, with at most 233 consecutive Q1 clocks. A fresh whole-core GHDL replay of raw register writes still gives a direct complementary reversal and 272 Q1-high clocks before watchdog shutdown. Releasing a 25 ns kill produces a 33 ns reassertion. A 64 ns kill stays off. Setting the sample count equal to the period gives 20 periods with zero frames and 2,400 Q1-high clocks. A separate sweep passed 512 interlock/permission combinations and 1,534 fault threshold sequences. |

The approved SPI master contract selects ADC124S101/ADC122S101-class framing. The specific board part remains open. TI defines the fourth falling-edge aperture and one-word-ahead channel selection for the ADC124S101. This fixture uses ideal hold and serial data, 16.5 V and 4 A full scales, and ideal source impedance. The fixture's host reads at the specified maximum of one fourth of the core clock. The actual MCU must meet frame timing and reliably capture each one-clock completion. [Project SPI contract](../../contracts/spi_master.md) · [TI ADC124S101 datasheet, pp. 16–17](https://www.ti.com/lit/ds/symlink/adc124s101.pdf)

## Rising load and component sensitivity

The 50 MHz, 200 kHz-PWM plant starts at 5 V input with a 15 V target. A resistive load steps from nominal 0.09 A to 0.81 A at 30 ms. KP=12, KI=4 and current feedforward=175 command units/A reproduce the previous experimental firmware profile. OVP is programmed to 0xF70, giving a first over-limit code of 3968, or 15.984375 V on this ideal ADC. The host disables drive during the later input change. The ±20% component sweep is a sensitivity experiment. Effective board tolerances are unknown.

Each passing cell lists **load dip (V) / settling (ms) / load peak (V)**. For trips, the cell gives the **post-shutdown peak** during the 2 ms observation. The proposed limits are a 2.2 V maximum dip, 5 ms settling into ±2%, and ±117 mV on the terminal 16-carrier mean.

| Inductor (µH) | Capacitor (µF) | 20 kHz host | 10 kHz host |
| ---: | ---: | --- | --- |
| 17.6 | 37.6 | 1.682 / 1.800 / 15.486 | 1.703 / 1.340 / 15.427 |
| 17.6 | 47 | 1.551 / 1.480 / 15.386 | 1.566 / 1.490 / 15.345 |
| 17.6 | 56.4 | 1.465 / 1.620 / 15.338 | 1.469 / 1.630 / 15.286 |
| 22 | 37.6 | 1.870 / 1.995 / 15.711 | 1.874 / 1.495 / 15.639 |
| 22 | 47 | 1.711 / 2.230 / 15.605 | 1.728 / 1.670 / 15.559 |
| 22 | 56.4 | 1.599 / 1.795 / 15.536 | 1.610 / 1.825 / 15.502 |
| 26.4 | 37.6 | OVP, 16.214 V | OVP, 16.196 V |
| 26.4 | 47 | OVP, 16.145 V | OVP, 16.113 V |
| 26.4 | 56.4 | OVP, 16.059 V | 1.487 / 1.935 / 16.011 |

All 18 combinations were also run with the reset OVP for comparison. The continuously observed 16.011 V peak in the final protected cell illustrates the difference between a waveform peak and the voltage present at a discrete protection aperture. The chip kept switching through that short excursion. With the original KP=32, KI=4, zero feedforward and reset OVP, the nominal dips were 2.428 V and 2.495 V. Settling took 6.635 ms at 20 kHz and extended to the end of the 20 ms observation at 10 kHz. At 10 kHz the last 16-carrier mean reached 15.461 V.

**Load arrival phase.** At nominal components and a 20 kHz host, moving the rising load by 0, 1, 3, 5 and 9 PWM periods gave dips of 1.711–1.810 V. At 10 kHz, offsets 0, 1, 5, 10, 15 and 19 produced 1.728–2.119 V dips. A five-microsecond shift reduced the 10 kHz dip margin from 472 mV to 81 mV. These offsets cover part of the host phase space. Sensor error and MCU preemption were outside the sweep.

## Load removal and source transitions

| Nominal components and programmed OVP | 20 kHz host | 10 kHz host |
| --- | --- | --- |
| Remove 0.81 A to 0.09 A at 50 ms, while still at 5 V input / 15 V target | Stayed enabled, peak 15.950 V | OVP at 50.117 ms, 15.992 V at fault, 15.994 V post-shutdown peak |
| Continuous 5→20 V input / 15→12 V target with load changed to 2.7 A at 12 V | OVP at 50.397 ms, 16.488 V at fault, 18.195 V post-shutdown peak | OVP at 50.407 ms, 16.364 V at fault, 18.154 V post-shutdown peak |
| Disable throughout the known 10 ms input slew, then restart | Minimum 0.00024 V, final 12 V mean within tolerance | Minimum 0.00024 V, final 12 V mean within tolerance |

**Remediation trial.** Reducing feedforward to 140 units/A avoided the phase-zero high-L/low-C OVP at both rates, with 1.978/1.991 V dips and 15.962/15.913 V peaks. With a one-carrier offset, all nine component combinations, both rates and the load-removal test enabled, this same setting passed only 6/18. Three cases tripped on the rising load and nine tripped when it was removed. Trials at 110 and 155 units/A also tripped on nominal load removal at 10 kHz. These results do not establish a replacement gain set. The existing hardware threshold stays armed in the protected runs.

## Reproduction

Run from the repository root with GHDL, Verilator, a C++ compiler and Python with NumPy on PATH. `run.sh` builds once and checks both cadences for the baseline drive and the protected nominal rising-load profile. The negative controls below require an OVP in the named phase and the correct latched STATUS bit. Removing `--expect-ovp` makes any trip fail the ordinary qualification. The component loop deliberately continues through failing operating points.

```sh
OUT=/tmp/power-audit bash hil/model/tests/boost_loop/run.sh
sim=/tmp/power-audit/obj/Vtb_boost_loop
profile() {
    python3 hil/model/qualify_boost.py "$sim" --kp 12 --ki 4 \
        --load-feedforward 175 --ovp-write 0xf70 "$@"
}
profile --expect-ovp return
profile --release-load --pause-line --cadence 20 --expect-ovp release
profile --release-load --pause-line --cadence 10
for l in 17.6 22 26.4; do
    for c in 37.6 47 56.4; do
        for k in 10 20; do
            profile --ind-uh "$l" --cap-uf "$c" --cadence "$k" --pause-line || continue
        done
    done
done
profile --cadence 20 --load-phase 1 --pause-line
python3 hil/model/tests/test_model.py
python3 hil/model/first_numbers.py --out /tmp/power-model-report
```

The independent E1–E6 Python model replay observed a 4.036 A initial peak for a 2 A current limit before settling to a 2.068 A mean, and 3.322 V maximum tracking error during its 20→5→20 V input sweep. All 15 delay operating points satisfied the model's stability criterion. The two three-period-delay boost cases took 5.255 ms to settle. Those operating points use the model's controller every PWM period. The serial-pin firmware-rate results above use one control update every 10 or 20 PWM periods.
