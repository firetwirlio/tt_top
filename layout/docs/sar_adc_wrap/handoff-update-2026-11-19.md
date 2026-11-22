# SAR handoff update (2026-11-19)

A quick update on the SAR handoff:

1. **New GDS on calvin/sar-front-end** (`layout/gds/sar_adc_wrap.gds`, commit 90b1f05).
   - The layout is the same, and the LEF is unchanged.
   - The earlier GDS had the urpm marker (79/20) on the two reference resistors at 0.75 µm. That fails TT's KLayout FEOL check `MR_urpm.WID.1`, which needs 1.27 µm.
   - The new file passes TT's Magic DRC and the KLayout FEOL, BEOL and offgrid checks with 0 errors.
   - If you already pulled the old one, please re-pull.

2. **Top-level streamout.** Some Magic setups re-generate that urpm marker at 0.75 µm when they re-write a GDS. Please make sure your flow copies the SAR GDS as-is (Magic GDS readonly, or a KLayout merge), and run KLayout FEOL on the final top GDS.

3. **Also on that branch now:**
   - `layout/spice/sar_adc_wrap.spice`: the block netlist, for full-chip LVS.
   - `ip/tt06_sar/`: the 49 tt06-sar cells with their license and README, following the repo proposal (D-20261118-sar-macro-source).
