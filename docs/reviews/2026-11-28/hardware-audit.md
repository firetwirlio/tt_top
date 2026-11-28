# Hardware audit after the November 28 merges

**Hold tapeout.** The November 28 route is the first candidate in this review with a reported passing Tiny Tapeout precheck. It still has 58 slow-corner transition violations. The public submission lacks the top GDS and LEF. PR 46 changes the digital logic after that route. It needs its own integrated layout, extracted timing, full-chip LVS, precheck and build-server result.

## Revisions examined

| Revision | What it contains |
|---|---|
| Private `main` · `ef4f9cf` | Refreshed from GitHub. The controller, SAR integration and contract benches have not reached this branch. |
| Private `rtl/resize-2x2` · `51a27df` | Release branch after the verification merge and placement change. PR 43 merged to `rtl/core-top`. The route in the release report belongs to `5779197`, with hardening config `82cf292`. |
| Private PR 46 | November 27 remediation reconciled with `51a27df`. All sim points from both sides of the merge were retained. DPWM and SAR RTL plus the bench sources used in the final digital replay are present at `2c8a230`. Additional commits cover firmware, analog verification, signoff and the plant. |
| Private analog handoff · `190a938`, PR 45 | Frozen SAR layout and independent reference-schematic comparison. PR 45 changes the source drawing and its verification. |
| Public `main` · `2ef4e6c`, PR 2 | Main now selects `tt_um_cdbn_psu` and 50 MHz. PR 2 incorporates that merge, documents the actual pins and fixes viewer deployment. |

[Release owner's route and precheck report](release-readiness.md) · [November 27 remediation and original experiments](../2026-11-27/remediation.md) · [Controller PR](https://github.com/firetwirlio/tt_top/pull/46) · [SAR schematic PR](https://github.com/firetwirlio/tt_top/pull/45) · [Submission PR](https://github.com/firetwirlio/CDBN-TTO-SKY26D-analog/pull/2)

## Disposition at a glance

| Priority | Fixed at the stated interface | Partial | Open | Total |
|---|---:|---:|---:|---:|
| P0 | 2 | 3 | 2 | 7 |
| P1 | 22 | 8 | 4 | 34 |
| P2 | 4 | 3 | 1 | 8 |

The two P0 fixes cover reference-controller boost drive and host enable after an independent ASIC reset. The five remaining P0s are **REL-01** (release layout), **PHY-01** (slow-corner slew), **PWR-02** (endpoint commutation), **ADC-01** (loss of sensing under raw configuration), and **ANA-01** (analog extraction signoff). Each row below identifies the evidence still needed.

## Previously reported findings

The status below applies to the reviewed PRs. **Fixed** identifies the specific interface at which the repair was verified. **Partial** identifies a demonstrated improvement and a remaining acceptance condition. **Open** identifies a reproducible failure, missing artifact or outstanding physical decision.

| ID | Priority | Status | Evidence and what remains |
|---|---|---|---|
| REL-01 | P0 | Open | The public layout job stopped at the missing top GDS. The matching LEF is also absent. Export the approved, post-fix routed assembly and advance the private submodule only after signoff. |
| PHY-01 | P0 | Open | The release owner reports **58** slow-corner slew violations, improved from 134, with nominal and fast corners clean. Reported worst setup/hold slack is +5.19/+0.11 ns across nine corners. Obtain the endpoint list and repair or formally disposition the violations on the new route. |
| PWR-01 | P0 | Fixed in reference controller | The boost mapper bounds the longest dithered command against dead time and watchdog settings and preserves the target ratio. The pin-level closed loop reaches boost and returns to buck. Raw endpoint writes can still trip the watchdog. |
| PWR-02 | P0 | Partial | Direct reversal between continuous-drive endpoints omitted the blank interval. SAT proves mutually exclusive digital commands. The supported host bounds duties. Agree on an endpoint exception or qualify the driver's interlock and turnoff before applying arbitrary commands. |
| ADC-01 | P0 | Partial | At sample point 250 and period 250, the raw interface produced zero new frames over 20 periods and kept Q1 high for 2,400 clocks in total. The host rejects this timing. Raw SPI and an MCU that halts still require a device-level or independent board response. |
| ANA-01 | P0 | Partial | Fresh Magic extraction from the actual macro GDS produced 5,395 explicit capacitors and 88 missing-terminal warnings. The simulations use the extracted capacitances. The analog owner must disposition the warnings, including those connected to comparator nodes, against the selected streamout. |
| REL-02 | P1 | Fixed in exporter | Publication now checks current harden inputs, outputs, geometry and metrics, plus a passing pinned precheck for the same staged bytes. The full verification run always stages privately. See the release fault injections below. |
| REL-03 | P1 | Fixed in public PR | Datasheet and metadata agree with the firmware-controlled top. Wrapped GHDL SPI bring-up reads the expected chip ID, asserts and clears kill, reads both converter interfaces and keeps all four gate commands low. |
| PHY-02 | P1 | Partial | The routed and strengthened SAR abstracts have matching GDS/SPICE and all 16 pin rectangles. Their routing obstructions differ. Supply checks now use the placed macro at (0.46, 2.72) µm. Archive extracted reports for the chosen abstract and rebuilt top. |
| PHY-03 | P1 | Partial | OpenSTA returned 576 min/max path reports across three libraries, three loads and two I/O budgets for all 16 shutdown paths. At the slow corner the largest modeled delay grew from 2.142 ns at 30 fF to 13.472 ns at 500 fF, with no routed wire RC. Digital logic and an enumerated timing report cannot establish physical turnoff at the gate driver. Extract all 16 paths from the final route and correlate system turnoff. |
| TOOL-01 | P1 | Fixed in hardening flow | Failed metrics or invalid physical views make the harden gate fail. Its regression now also rejects the obsolete supply connections and a positive slow-corner violation count. |
| PWR-03 | P1 | Open | A 25 ns raw kill allowed Q1 to reassert for 33 ns before sticky capture. The 64 ns control stayed off. Verify a latch or guaranteed pulse width and the actual board driver delay. |
| ADC-02 | P1 | Open | A frozen in-range ADC produced 20 apparently valid frames in 100 µs with Q1 still switching. A separate stuck-low test returned zero on both channels while frame-complete continued pulsing. Qualify an independent overvoltage path and sensor diagnostics. |
| ADC-03 | P1 | Fixed in RTL and supported host | Sample point transfers on a carrier boundary. The host changes period and sample position with drive inhibited and drains old acquisition state. |
| ADC-04 | P1 | Fixed for paired SPI readback | The host uses captured generation and age, retries at a new completion after a torn read and fails within its deadline. The ADC acquires its two channels sequentially. Matching registers to a frame does not make the two analog apertures simultaneous. |
| ADC-05 | P1 | Partial | Board calibration can interpolate between two measured SAR endpoints and reject extrapolation. The final divider, bias, calibration data and intermediate residuals remain unmeasured. |
| FW-01 | P1 | Fixed in reference host | Startup arms OVP/OCP before drive, defers UVP through the measured rise and stops on a startup deadline. The refreshed work also tests independent chip resets during MCU execution. |
| FW-02 | P1 | Fixed in reference controller | The setpoint ceiling reserves a reachable code for overvoltage detection. Confirm sensor headroom and transfer tolerances on the populated board. |
| FW-03 | P1 | Partial | Closed-loop tests exercise both 20 and 10 kHz hosts. End-to-end MCU execution time, bus latency under load, control gains and agreed operating limits still require qualification. |
| FW-04 | P1 | Partial | The host validates both commanded duties and asserts inhibit on a returned I/O failure or mismatched readback. Two independently writable live registers still expose a torn command if the MCU stops between them. |
| FW-05 | P1 | Partial | Load and source disturbances were repeated with the switching plant and serial ADC. The operating limits and actual board component values still require qualification. See the power results below. |
| ANA-02 | P1 | Fixed in PR 45 | All six capacitor instances and two divider resistors match the corrected schematic. The analog branch also records its source decision as proposed; review is pending. Doubling one primitive or an entire bank used to pass the comparison. All three mutations now fail. Full-chip LVS remains a release gate. |
| ANA-03 | P1 | Open | At TT, a 50 kΩ source with no added shunt reproduced the ideal-source codes. Adding the suggested upper-end 100 nF held all seven readings at 93 during a 37 µs source sequence; 99% settling takes about 23 ms. Measure the populated board's actual bias, source impedance, filtering and startup trajectory. |
| SAR-01 | P1 | Fixed in host read path | Host consumption requires a recent, unconsumed SAR-complete edge. A plain register read still returns the last result. |
| SAR-03 | P1 | Partial | The wrapper allows an additional clock for data settling. Extracted timing is available at the macro pins; the final routed bus-to-DONE skew and synchronizer loads still need signoff. |
| PHY-04 | P2 | Open | Reset assertion reaches the gates immediately. Clean asynchronous reset release still needs an upstream guarantee or measured recovery/removal at the flops. |
| PHY-05 | P2 | Partial | Standalone KLayout ran 99 FEOL, 92 BEOL and 75 off-grid rule categories with zero markers on the frozen macro. Bad-geometry controls produced 2, 3 and 8 markers. Fresh Magic import on the 5 nm grid reproduced the two 1.27 µm-resistor markers. Resolve this tool/streamout difference on the final top. |
| DOC-01 | P2 | Fixed | The bring-up review and host guide now distinguish the 271-clock reset limit from the 287-clock limit at 0x0110. Pin tests check the actual trip clocks, including 272 at 0x0100 and 288 at 0x0110. |
| SAR-02 | P2 | Partial | A DONE sampled on or before the next launch used to publish an old result. The fix ignores that synchronized edge without using the metastability-prone first stage. An old physical response first arriving after a launch still needs an analog bound or explicit transaction identity. |
| VER-01 | P2 | Fixed in contract benches | Four SystemVerilog benches now run directly under Verilator. The DPWM samples, delayed shutdown/protection monitors and SAR edge timestamps execute across three seeds. |
| VER-02 | P2 | Fixed in model | The model retains a paired ADC sample across a PWM boundary and reports an invalid sample point that never strobes. This restores coverage of timing settings that previously raised a Python TypeError. |
| ANA-04 | P2 | Partial | Waveform checking now spans the conversion and hold interval. A single solver run still needs confirmation when a missed conversion or discontinuity changes a release decision. |

## Additional findings and fixes in this refresh

| ID | Priority | Disposition | Failure, repair and verification |
|---|---|---|---|
| ANA-07 | P1 | Open | At the slow process corner, 100 °C and 1.60 V supply, a 0.70 V input following 1.60 V yielded code 169 while 1.45 V yielded 162. Gear and trapezoidal integration returned identical codes at all seven points. At nominal supply and temperature the corresponding codes were 85 and 151. The preceding 1.60 V input exceeds the intended 1.45 V board ceiling. Both solvers kept the codes ordered on a separate 11-conversion sequence confined to 0.70–1.45 V. Repeated 1.45 V inputs still differed by three codes. Unloaded data lag reached 1.075 ns, exceeding the previously proposed 1 ns envelope. Establish the qualified rail, input history and physical source range before using the SAR for feedback. |
| PHY-07 | P1 | Fixed in timing report | The shutdown-path report returned success even with negative slack on 16 paths. A tightened 0.1 ns budget now fails and identifies the paths. Physical closure still requires extracted routing delays and board loads. |
| FW-08 | P0 | Fixed in reference host | An ASIC reset with the MCU still running could clear the programmed limits between prepare and enable. With healthy ADC frames the old startup returned success with OVP and OCP at reset, outside the reachable digital trip range. The host now checks the programmed nondefault OVP value after writing the one-shot unlock key. A subsequent reset clears that key. Five startup injection points plus resets while rising and running exercised the failure and lockout paths. |
| FW-06 | P1 | Fixed in reference host | A previous host left DEADTIME at zero and the watchdog at 4,095 clocks. Takeover enabled those settings. Startup now programs and verifies the selected gate timing while disabled. Live writes enforce the watchdog, dither margin and 75% boost ceiling. Readback and dropped-write tests cover both independent duty writes. |
| FW-07 | P1 | Fixed in reference host | On a 215-clock carrier the old host tore 94 consecutive reads in 20,000 clocks while the converter was healthy. Retrying after the next captured generation and checking the two-transfer budget restored progress at all 215 start phases. Nominal tests covered another 250 phases and 125 injected stalls. |
| FW-09 | P2 | Fixed in reference host | A one-clock read budget could still start a 107-clock SPI transfer. The supervisor now checks the remaining budget before starting the frame. An insufficient budget returns with the output unchanged. |
| ADC-06 | P1 | Partial | Resetting the controller after the first 16 SCLK edges left an independently powered ADC on its current channel. The first completed frame reported V/I as 0xABC/0xABC instead of 0x456/0xABC. The next frame recovered. The reference host's disabled drain and new baseline passed both warm-reset cases. The public procedure tells other clients to discard the first pair; the raw valid signal still reports it. |
| PHY-06 | P1 | Fixed in signoff checker | The release branch shifted the SAR one site. The old checker rejected the new supply stripes and accepted the old coordinates. It now derives the pin windows from the selected LEF and configured placement and rejects unsupported orientation. Positive and stale-placement controls passed. |
| REL-04 | P1 | Fixed in public PR | A feature push or a run with failed precheck could start a Pages deployment. Viewer deployment now requires both precheck success and the default branch. |
| REL-05 | P1 | Fixed in publisher | Passing harden receipts alone could install views that never passed TT precheck. A passing precheck now records hashes of the checked GDS, LEF, Verilog and metadata, along with the pinned tools revision and PDK name. Missing or mismatched evidence blocks publication. |
| REL-06 | P1 | Fixed in verification flow | An inherited export flag let the full test run install files before precheck failed. The precheck sim point now explicitly selects dry-run staging. A failing precheck with the flag supplied through either the environment or GNU Make leaves the public fixture untouched. |
| VER-03 | P1 | Fixed in test runner | A selected passing run could overwrite a failed full-run report. Selecting a full-only point in quick mode could also succeed with zero points. The runner isolates filtered output, records the selected IDs and rejects empty or out-of-set runs. |
| VER-04 | P1 | Fixed in lint | On stock macOS Bash 3.2, failed file enumeration could report a clean lint run without inspecting HDL. Portable enumeration now checks the inventory command. Deliberately broken VHDL with spaces in its filename, failed Git enumeration and missing Vivado executables all return failure. |
| MOD-01 | P1 | Fixed in reference plant | With all gates off, zero inductor current, open load, 20 V input and 12 V at the capacitor, the Python model created 4.847 A in 5 µs. The corrected model blocks the nonconducting path and applies ESR to the conducting path. The FPGA plant's independent zero-current control and model unit tests support the correction. |
| MOD-02 | P1 | Fixed in ADC test fixture | The old plant fixture sampled voltage and current together and ignored channel selection. The new emulator follows the ADC124S101 serial timing, samples the channels 1.92 µs apart at the tested clock and checks the exact source frame. Grounding its channel-select input fails. The physical board part and signal timing remain to be verified. |
| ANA-05 | P1 | Fixed in waveform verification | The previous checker inspected only the start of each 5 µs period. An injected extra DONE pulse or data glitch during the rest of a passing waveform escaped. Full-period pulse and hold checks reject both. |
| ANA-06 | P1 | Fixed in schematic comparison | Doubling the extracted device count through a SPICE multiplier could still yield an eight-device match. PR 45 expands multiplicities through nested instances. A doubled capacitor, resistor or whole bank now fails. |

The external ADC model follows the selected interface class. Each 16-clock transfer selects the input for the following conversion. Board-level analog bandwidth, settling and propagation remain outside the digital emulator. [TI ADC124S101 data sheet, Figure 5 and serial interface](https://www.ti.com/lit/ds/symlink/adc124s101.pdf)

## Digital verification

| Experiment | Result |
|---|---|
| Contract benches | On the pulled release RTL, the independent GHDL/Verilator replay with the historical bench adapters passed 509 runtime checks at each of three seeds plus the register-table comparison. The final PR RTL at `2c8a230` passed the same 1,527 runtime checks with the committed benches directly, plus the table comparison. Includes reduced/full core benches, three SAR configurations, two SPI-master divisors and 1,000 generated DPWM vectors. |
| Shutdown logic | Yosys proved arbitrary register state cannot command both devices in either leg or keep a gate high under reset, deselect, raw kill or raw OCP. Each of the four physical command outputs had a high-state witness. Constant overlapping gates failed the safety assertion; forcing the outputs low failed the reachability control. Separate GHDL replay covered 512 gate/permission combinations and 1,534 threshold sequences. |
| SAR crossing | 80,000 phase/settling cases spanning both 1.0 and 1.1 ns of data lag, plus 1,920 rearm cases across 16 dividers and three timeout settings passed. Induction proved each valid result requires a raw DONE rise sampled after launch, under the proof's reset model. The old RTL produced a counterexample; holding valid low failed the reachability check. |
| Analog macro | 78 per-conversion observations cover supply, process, temperature, input history, integration method and source loading. The wide slow/low-rail sequence fails the transfer-ordering check and preserves all seven failed-corner measurements. Digital phase sweeps show the measured lag can be captured at the wrapper inputs. Analog transfer error and routed capture skew remain separate signoff questions. |
| Area | GHDL/Yosys/ABC mapped the updated core to 17,073.88 µm² and 374 flip-flops in the SKY130 HD typical library. The same mapping of the earlier round-three RTL measured 16,739.80 µm² and 364 flip-flops. The increase is 334.07 µm², about 2.0%. This is a cell-area estimate; routing, pads and the analog macro are outside it. |
| FPGA and host simulations | The standalone FPGA plant passed 26 checks over 1,332,141 clocks, including 100,000 gate-off clocks at zero current. The FPGA HIL scoreboard passed 25 checks. The UART bridge passed 14 checks at each of two parameter settings. These runs used the translated digital designs and testbenches. |

## Power and physical limits

| Stress or artifact | Measured result | Release implication |
|---|---|---|
| Rising load, 22 µH / 47 µF | At 20/10 kHz the protected experimental host dipped 1.711/1.728 V, settling in 2.230/1.670 ms. A 5 µs load shift increased the measured 10 kHz dip to 2.119 V. | The nominal rising-load case passed the proposed limits. MCU timing and actual board tolerances determine the margin. |
| Component sensitivity | Five of 18 combinations tripped OVP on load insertion. All five used 26.4 µH. The 18 runs cover three L values, three C values and two host rates. | The nominal pass cannot qualify the ±20% sensitivity range. A gain-change trial including both load edges passed only six of 18 cases. |
| Load removal and input slew | Nominal 90%→10% load removal tripped OVP at 10 kHz. During the continuous 5→20 V input change with a 15→12 V command, output peaked at **18.195 V** (20 kHz) or **18.154 V** (10 kHz) after shutdown. | Gate cutoff leaves stored energy in the plant. The interrupted restart recovered 12 V but allowed the output to collapse. Continuous operation through these transitions is unqualified. |
| Last routed top | The release owner recorded zero route/Magic/KLayout DRC, LVS and antenna errors and a passing TT precheck. Reported GDS SHA-256 is `4f8ae983c1909e6e9b25aee1bfe3cc7fdf5182ca35f697b3588a6c53475771cb`. The layout and extracted top-level parasitics reside on the project build server. | These results apply to the preceding digital implementation. Obtain the corresponding artifacts and rerun on the PR RTL. |
| Public submission | Documentation passed on `145d24f`. GDS packaging failed when copying `gds/tt_um_cdbn_psu.gds`; precheck and viewer were skipped. | A passing documentation job and the older private precheck cover different deliverables. The public layout remains a release blocker. |

[Full power-stage matrix, trial gains and reproduction commands](power-stage.md) · [Public documentation run](https://github.com/firetwirlio/CDBN-TTO-SKY26D-analog/actions/runs/46178725502) · [Public layout run](https://github.com/firetwirlio/CDBN-TTO-SKY26D-analog/actions/runs/46178725698)

## Reproduce the checks

Use the PR branch from the repository root. The portable contract replay requires GHDL, Verilator, a C++ toolchain, Python, NumPy and PyYAML. The proofs require Yosys. The analog extraction requires the SKY130A PDK, Magic and ngspice. The project build server supplies the native Xilinx tools and the pinned hardening environment.

```sh
python3 verif/portable/run_contracts.py --jobs 2
make USE_CONTAINER=0 test-host-supervisor test-boost-loop
make USE_CONTAINER=0 prove-gate-commands sar-ownership sar-settling
bash verif/submission/bringup.sh
python3 verif/test_harden.py
python3 scripts/tests/test_export.py
python3 scripts/tests/test_lint.py
python3 analog/sim/sar/test_replay.py
make sar-pex
# Reproduce the nonmonotonic low-rail case (expected to fail the transfer check).
make sar-pex SAR_PEX_ARGS="--corners ss_100C_1v60"
```

Local project entry points passed eight of nine quick points and fourteen of 29 full points. Missing Vivado executables prevented native FPGA/contract simulation and lint. The pinned LibreLane/PDK environment and routed artifacts were unavailable for harden and final precheck. No build-server status was present on the refreshed private PR at review time. The portable suites above supply additional functional evidence.

The last command characterizes the extracted macro. A failing physical corner is an audit result. Preserve the measured CSV and solver settings with the result. The unit tests and synthetic packaging fixtures exercise failure detection; they cannot supply a production layout artifact. [Mapped timing and geometry replay](physical-verification.md) · [Extracted SAR characterization and all 78 observations](../../../analog/sim/sar/characterization-2026-11-28.md) · [Analog extraction procedure](../../../analog/sim/sar/README.md)

## Signoff still needed

1. Blake and Calvin must select the final macro views, disposition the 88 extraction warnings, and bound the SAR supply, input range, source impedance and data timing.
2. Reharden the revised RTL. Resolve the 58 violations or record an approved disposition against the new endpoints, then obtain extracted shutdown timing, full-chip LVS, DRC, antenna and TT precheck for that exact layout.
3. Qualify the external ADC, independent inhibit and overvoltage response, reset release, driver blanking and actual loop deadline on the board. Repeat the failing load and line transitions with the measured component values.
4. Run the project's native full suite on the build server. Publish the approved bytes, update the private gitlink, and obtain a green public GDS and precheck run for the submission commit.
