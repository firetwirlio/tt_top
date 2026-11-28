# Extracted SAR transfer, supply and board loading

The slow-process replay at 100 °C and 1.60 V produced reversed codes even though each conversion generated one DONE pulse and the result remained stable after the read. The same GDS at a fixed 1.80 V passed the reference transfer checks at three process and temperature conditions. The low-rail case fails the transfer check. The output files include the rejected observations. [Per-conversion measurements](pvt-conversions-2026-11-28.csv)

## Reference stimulus

All seven conversions used the same ordered sense inputs of 0.80, 1.60, 0.70, 1.20, 1.45, 1.55 and 1.60 V. A falling clock starts a conversion every 5 µs, with 320 ns low. The supply also sets the digital logic levels and half-supply measurement threshold. The macro sees an ideal source and unloaded digital pins in this table.

| Process | Temperature | VDD | Method | Seven decoded results in order | Latest data transition after DONE |
| --- | ---: | ---: | --- | --- | ---: |
| TT | 27 °C | 1.80 V | Gear | 93, 164, 85, 129, 151, 160, 164 | 0.546 ns |
| FF | −40 °C | 1.80 V | Gear | 93, 164, 85, 129, 151, 160, 164 | 0.397 ns |
| SS | 125 °C | 1.80 V | Gear | 93, 162, 85, 129, 151, 158, 163 | 0.763 ns |
| FF | −40 °C | 1.95 V | Gear | 87, 153, 80, 120, 141, 149, 153 | 0.327 ns |
| SS | 100 °C | 1.60 V | Gear | 102, 166, **169**, 142, **162**, 177, 189 | 1.041 ns |
| SS | 100 °C | 1.60 V | Trapezoidal | 102, 166, **169**, 142, **162**, 177, 189 | 1.070 ns |

At low supply the 0.70 V sample immediately followed a 1.60 V input outside the intended 0.70–1.45 V board window. It read seven codes above the 1.45 V result. The repeated 1.60 V command returned 166 and 189. The two integrators agreed on every code. At 1.20 V the five distinct process, temperature and supply conditions yielded codes from 120 to 142. A single nominal gain and offset cannot capture this variation. The observed unloaded skew also exceeds the 1 ns assumption in the previous digital regression. The physical receiver needs routed loads, arrival skew and a qualified margin.

## Sense inputs confined to the planned range

We repeated the slow, 1.60 V condition from a fresh start with all commanded inputs confined to the board window. The 11-point order was 0.70, 0.85, 1.00, 1.15, 1.30, 1.45, 0.70, 1.45, 0.70, 1.20 and 0.80 V. Both integrators passed the ordering check. The first ramp returned 92, 107, 122, 137, 152 and 161, followed by 93 and 164 on the first full-range reversal and return. The next 0.70 V command produced 92 with Gear or 93 with trapezoidal integration. Both finished at 142 and 102. A repeated 1.45 V input thus differed by three codes in both runs. Latest unloaded data after DONE was 1.035 ns with Gear and 1.075 ns with trapezoidal integration.

These 22 conversions bound the observation to particular histories. Qualify startup, supply excursion, out-of-range recovery and the permitted error at a repeated input before enabling feedback based on this transfer. To verify the digital receiver, retain the original 1 ns timing test and also exercise the newly observed skew with margin.

## Source resistance and board filtering

The analog handoff suggests at most 50 kΩ source resistance and describes an optional 1–100 nF capacitor at the pin. At TT, 27 °C and 1.80 V, 50 kΩ with zero added shunt capacitance gave the same seven codes as the ideal-source control. Adding 100 nF held all seven codes at 93 while the commanded source ranged from 0.70 to 1.60 V. The pin measured 0.79999 to 0.80312 V before the seven conversion edges. This input path has a 5 ms time constant and takes about 23 ms for 99% settling after a step. The SAR accurately reported a slowly changing pin in that test. Choose the board filter from the allowable feedback delay, startup trajectory and source impedance. A fresh conversion alone cannot detect this lag.

## Conditions and replay

The GDS SHA-256 was `dd17196e08ceed7b478e13d767f592d9c0e9b53c75e625c74904634432573970` on both the analog handoff and the digital integration branch. Magic 8.3.464 extracted 5,395 explicit capacitors with a 0.01 fF threshold and reported 88 feedback items. The independent local toolchain used the same technology and model sources recorded in the [replay instructions](README.md). ngspice 47 used relative tolerance 0.0005. Each process and temperature pair with 1.60 V or 1.95 V matches the corresponding SKY130 HD slow or fast timing-library condition. The measurements use the SAR transistor models and fresh macro extraction. The analog owner must define the product operating range, error limits, released board transfer and warning disposition. The measurements characterize deterministic stimuli, supply and process. Device mismatch and routed receiver timing require separate evidence.
