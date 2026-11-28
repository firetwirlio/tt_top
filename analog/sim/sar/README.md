# SAR macro extraction and conversion replay

From the repository root, run `make sar-pex`. This uses the EDA image in `env/versions.txt`. Use `make sar-pex SAR_PEX_ARGS="--corners tt"` for a nominal replay. With a local toolchain, set `PDK_ROOT` and run `make sar-pex USE_CONTAINER=0`. `MAGIC`, `NGSPICE`, `MAGIC_TECH` and `SKY130_MODELS` override the two executable paths, SKY130A Magic tech file and ngspice model-library path. Provide the complete PDK model tree, including the corner files referenced by that library.

Each invocation uses a fresh directory under `build/sar-pex/`. It records checksums, extraction settings and feedback, the generated netlist and circuit decks, raw waveforms and `measurements.csv`. For a release record, also save the tool versions, container digest and installed PDK revision. Numerical replay uses the GDS in this checkout. The existing `layout/spice/sar_adc_wrap.spice` is a connectivity view for LVS. It omits the plate coupling that stores charge in the SAR DAC.

Magic flattens the macro and retains capacitances above 0.01 fF. Keep the 5 nm grid active from GDS import through SPICE generation in one process. Splitting export into a new process with the default grid changes device dimensions. The 2026-11-27 baseline used Magic 8.3.464, the SKY130A technology from open_pdks `c6d73a35f524070e85faff4a6a9eef49553ebc2b`, and ngspice 47. The GDS SHA-256 was `dd17196e08ceed7b478e13d767f592d9c0e9b53c75e625c74904634432573970`. It yielded 5,395 explicit capacitors. The ngspice model sources used in that replay were fossi-foundation/skywater-pdk-libs-sky130_fd_pr revision `29b55153fd9f4badef05a02667184b81789d1f61`.

## How to read the measurements

- The stimulus enables channel 0, applies 1.8 V power, samples on a 5 µs period and gives the ADC 320 ns to convert. Each requested input has a DONE pulse. The two nominal reference points use the codes published by the analog designer. The guard allows one code of difference for this independent extraction. [Issue 6, simulation handoff](https://github.com/firetwirlio/tt_top/issues/6#issuecomment-6987798726)
- `last_data_minus_done_ns` compares the last observed data-bit threshold crossing with the rising DONE edge, at the macro pins and half supply. A positive value measures data arriving after DONE. A blank means the data never crossed the threshold in that observation window. Characterizing the receiving flip-flops also requires the routed delays, loads and skew of all eight bits and DONE at their first synchronizers. The unloaded macro simulation cannot provide those figures.
- The two physical poly resistors identify the on-chip reference node in the flattened netlist. The replay checks both resistor lengths and connections, along with the six 14 × 30 µm MIM capacitors between the reference and ground. The CSV shows the reference before conversion, its minimum and maximum over the conversion and early recovery window, and its value 100 ns before the next nominal sample. Input transitions during the intervening sampling phase are intentional. These are reference voltages stimulated by the ADC itself.
- The normal board design range is approximately 0.70–1.45 V at `ua[0]`. The fast/−40 °C measurements at higher voltages probe the documented error region. A repeatable transient with ideal input and a fixed process corner cannot establish the probability of an intermittent or mismatch-induced error.

## Measured reference response

The 21 conversions in [reference-conversions.csv](reference-conversions.csv) use the GDS, tools and models identified above. The voltage sequence was 0.80, 1.60, 0.70, 1.20, 1.45, 1.55 and 1.60 V. The nominal checks produced codes 93 and 164 at the first two inputs. Each corner completed all seven conversions. The largest voltage drop is measured from the value at the falling clock threshold to the lowest value during the next 800 ns, including the 40 ns observation lead-in. Recovery is the reference voltage 4.9 µs after the edge, rounded to 10 µV.

| Process and temperature | Largest reference drop (mV) | Recovered reference (V) | Shortest DONE pulse (ns) | Latest data after DONE (ns) |
| --- | ---: | ---: | ---: | ---: |
| TT | 54.70 | 1.18652 | 279.44 | 0.547 |
| FF | 55.67 | 1.18743 | 290.13 | 0.397 |
| SS | 54.99 | 1.18531 | 263.84 | 0.763 |

The reference response includes switching charge from the extracted ADC with an ideal input source and unloaded output pins. The analog owner still needs to determine allowable error over process, mismatch and the intended board loading. The data-to-DONE delays are inputs to the routed bus capture check.

## Release review

The 88 missing-terminal warnings in the independent baseline all localized to the original `SUNSAR_PCHDL` (45) and `SUNSAR_NCHDL` (43) device-cell layouts. In the baseline, 66 fall under the tap-cell hierarchy and 22 under the comparator kickback cell. All 45 PMOS and 33 NMOS have all four extracted terminals at the same supply. The remaining 10 NMOS have distinct gate and bulk connections, with source and drain joined at two internal comparator nodes. This is consistent with the five drain/source-strapped MN1–MN5 instances in each of the two kickback cells in the connectivity SPICE. `warning-devices.csv` links each new warning rectangle to its flattened transistor record. Review unexpected topology or counts and obtain the analog owner's disposition. Retain the logs with the candidate and document changes to the warnings. The port-level interconnect, corner responses, and correct reference-device dimensions do not by themselves classify these warnings as harmless.

Confirm the actual board transfer function with its component values and tolerances, including at startup. For example, a divider to ground mapping 15 V to 1.45 V does not reach 0.70 V until about 7.24 V output. Characterize a level-shifted divider or a qualified external-ADC startup path if the operating range extends below this point. Record the transition conditions, sensor validity, firmware response to missing conversions and the measured pin range before enabling the power stage. Board component selection and full-range operating limits remain with the board and analog owners.

## Supply corners and full-period checks

The default `tt ff ss` cases apply 1.80 V at 27, −40 and 125 °C respectively. To use the process, temperature and supply combinations from the SKY130 HD fast and slow timing libraries, run the following from the repository root. `PDK_ROOT` and tool-path overrides work as above.

```sh
make sar-pex SAR_PEX_ARGS="--corners ff_n40C_1v95 ss_100C_1v60"
make sar-pex SAR_PEX_ARGS="--corners ss_100C_1v60 --method trap"
python3 -m unittest discover -s analog/sim/sar
```

The optional `--method trap` repeats a case with trapezoidal integration using the same tolerances, extraction and stimulus as the default Gear method. Compare completion, codes and timing per input.

The two additional conditions use FF at −40 °C and 1.95 V, and SS at 100 °C and 1.60 V. The clock and enable inputs follow the same rail. Both the Python waveform reader and the independent ngspice measurements use half the applied supply as the threshold. The sense input uses the same absolute voltages at every supply so the transfer can be compared for a board front end that maintains the same pin voltage.

The reader checks every recorded interval between successive falling conversion edges for one DONE pulse and holds the decoded result from the read near 310 ns until the following conversion. The final observation extends to the end of the transient. Column order, finite values and strictly increasing sample times are also checked. A pulse or a toggled bit injected at 5.001 µs in the nominal reference run was accepted by the previous reader, which searched only to 800 ns after each falling edge. The full-period reader rejects each mutation independently. Routing, pin loads, mismatch and the populated board remain separate qualification inputs.

Use `--board-range` for eleven conversions confined to 0.70–1.45 V, including two immediate 1.45-to-0.70 V steps. `--source-ohms` inserts a resistor between the voltage generator and the extracted macro pin. `--shunt-nf` adds an external capacitor from that pin to ground. The CSV records the commanded voltage and last recorded pin voltage before the clock falls. The reference stimulus retains its two published TT code checks. Both sequences test code ordering across all in-range commands, including repeated voltages with different input histories. Raw waveforms and measured rows are written before a reversed or flat transfer fails the comparison.

```sh
make sar-pex SAR_PEX_ARGS="--corners ss_100C_1v60 --board-range"
make sar-pex SAR_PEX_ARGS="--corners ss_100C_1v60 --board-range --method trap"
make sar-pex SAR_PEX_ARGS="--corners tt --source-ohms 50000"
make sar-pex SAR_PEX_ARGS="--corners tt --source-ohms 50000 --shunt-nf 100"
```

The [November 28 characterization](characterization-2026-11-28.md) records 78 extracted conversions, including the failing low-rail transfer, two bounded-range sequences, and the external RC comparison.
