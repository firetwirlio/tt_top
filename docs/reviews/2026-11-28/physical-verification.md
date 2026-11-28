# Physical verification on November 28

**The slow-corner slew gate remains open.** The release owner reported 58 violating pins on the routed candidate at `5779197`, down from 134. Setup worst slack was +5.19 ns, hold worst slack was +0.11 ns, and the owner recorded clean routing DRC, Magic, KLayout, LVS, antenna and TT precheck. The complete routed data is on the project build server. The following experiments cover the updated PR’s source and macro GDS. [Routed candidate review](release-readiness.md)

## Shutdown timing on a mapped netlist

Each falling transition on reset, enable, overcurrent or hardware kill must reach each of the four gates. OpenSTA found all 16 input-to-output pairs at both minimum and maximum delay. The table gives the longest maximum-delay arrival across all 16 pairs, with a 0.2 ns input transition and zero external input delay.

| Cell library | 30 fF load | 100 fF load | 500 fF stress load |
| --- | ---: | ---: | ---: |
| Slow, 100 °C, 1.60 V | 2.142 ns | 3.973 ns | 13.472 ns |
| Typical, 25 °C, 1.80 V | 1.208 ns | 2.190 ns | 7.443 ns |
| Fast, −40 °C, 1.95 V | 0.831 ns | 1.486 ns | 4.983 ns |

A second run at each corner and load applied 4 ns input and output timing budgets. Across the 18 configurations, 576 endpoint reports completed and all maximum-delay paths met the 25 ns constraint. The delays describe the mapped digital logic under the stated loads. Routed wire parasitics, pad cells, package, external driver and power-switch turnoff still require extracted timing or measurement. High loads can also exceed cell slew limits.

**The shutdown reporting command previously returned success with violating paths.** Tightening only the test constraint to 0.1 ns produced 16 negative slacks while the command still exited zero. It now reports every violating pair and exits unsuccessfully. The same negative control failed as expected under OpenSTA.

To replay, put GHDL, Yosys and OpenSTA (`sta`) on PATH and run the command below from the checkout. Each experiment writes its full path reports under `build/mapped-shutdown/`. The toolchain used here was GHDL 6.0.0, Yosys 0.71+134 (`f960e9729`) and OpenSTA 3.2.0 (`39f9dec68`). The Sky130 HD libraries came from the Volare Sky130 release `c6d73a35f524070e85faff4a6a9eef49553ebc2b`.

```sh
python3 verif/physical/mapped_shutdown.py "$PDK_ROOT/sky130A/libs.ref/sky130_fd_sc_hd/lib"
```

The synthesis used the production source manifest and the SAR black box. The RTL tree was `9d3e991913b73553219119bf8805f9ad525da538` and the register-map package blob was `1ed434544c9472b7acaec19da44f471a0b3b4f66`. Yosys mapped 1,537 HD cells. The generated netlist SHA-256 was `bb7a1834f5158d7ba7bb914d52d5de301ef567980f557060b1de39fe448005cc`. The experiment’s base SDC controls stimulus and load. The checked-in top SDC supplies the 25 ns limit.

## SAR placement and design rules

The latest floorplan places the macro at (0.46, 2.72) µm. The old PR checker rejected its specified power stripes and accepted stripes aligned to the former x = 0 placement. The new checker translates the configured SAR LEF power rectangles into top coordinates. Regressions cover the current location, a moved instance, stale coordinates, crossed supplies and unsupported orientation. All 16 signal and supply pin rectangles match across the two SAR abstracts. None of the 14 signal pins intersects a configured top routing obstruction. The strengthened analog abstract adds metal obstructions and still requires a routed DRC/LVS run if selected. [Routed assembly checks](../../../layout/digital/tt_um_cdbn_psu/verification.md)

The SAR GDS SHA-256 was `dd17196e08ceed7b478e13d767f592d9c0e9b53c75e625c74904634432573970`. KLayout 0.30.14 reran TT’s pinned rule deck, blob `6f1aeb8b514d202bb8a9404c3c8cefa6a93a8a23`. FEOL, BEOL and off-grid runs returned zero markers across 99, 92 and 75 rule categories. Deliberately invalid control geometry produced 2, 3 and 8 markers respectively. A fresh Magic full-style import on a 5 nm grid reported the two reference-resistor `rpm.1` markers seen in the previous audit. Keep that tool difference with the final top-level signoff evidence.
