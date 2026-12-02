# Analog sign-off for the Nov 28 candidate (Calvin, 2026-11-30)

This covers the two analog audit items in docs/reviews/2026-11-28/hardware-audit.md: ANA-01 and ANA-07. The SAR block in the candidate is calvin/sar-front-end 3b3e9d4 (190 x 211 um). That is the same GDS as the audit's extraction (sha256 dd17196e...).

## ANA-01: 88 Magic extraction warnings. Accepted, no layout change.

All 88 warnings are in tt06-sar's own device cells, which I copied unchanged: SUNSAR_PCHDL (45) and SUNSAR_NCHDL (43). The audit's own breakdown sorts them into two groups:

- **78 are dummy and tap devices.** That is all 45 PMOS and 33 of the NMOS. Each has all four terminals on one supply, so they carry no signal. They're there to keep the layout regular, as tt06-sar intends.
- **10 are the comparator's kickback devices.** They are MN1-MN5 in each of the two kickback cells. Drain and source are tied together on purpose, so each one works as a small capacitor on a comparator node. The connectivity netlist (layout/spice/sar_adc_wrap.spice) has the same five strapped devices per cell.

None of these devices is new or changed by me. My checks agree with the audit's:
- SAR-level LVS matches.
- Blake's full-chip LVS on the candidate is 0 errors.
- Your extracted simulation, using these same parasitics, gives the published codes (93 and 164) at TT.

So the warnings come from how Magic reports these intentional dummy and strapped devices. They are not missing connections.

## ANA-07: low-supply transfer. Accepted for rev A, with limits on how the SAR is used.

**What was seen.** At ss / 100 C / 1.60 V, a 0.70 V input read 169 when it came right after a 1.60 V input. 1.60 V is above the 0.70-1.45 V range Blake and I agreed for ua[0] (Nov 18).

**Inside that range it passes.** With every input kept inside 0.70-1.45 V at the same corner, the codes stay in order with both integrators. The two cases:
- A repeated 1.45 V input read 3 codes apart.
- A repeated 0.70 V input read 1 code apart.

That's within the ~6.4 usable bits we already planned for.

**Other effects, all expected:**
- **Gain moves with supply.** The reference (~1.19 V) comes from a divider on VDD. So at 1.60 or 1.95 V supply the codes shift compared with 1.80 V, as the audit shows. Firmware calibrates gain and offset on the board.
- **Data arrives up to 1.075 ns after DONE (unloaded).** Blake's sar_if waits an extra clock before reading. The audit's crossing sweep passed 80,000 cases at 1.0 and 1.1 ns of lag.

**Limits for rev A:**
1. **Keep ua[0] inside 0.70-1.45 V.** The board divider is chosen for this range.
2. **Treat a reading above 1.45 V as out of range.** After one, discard the next conversion.
3. **Don't let the SAR be the only protection.** Overvoltage and current limit stay on the external ADC and the firmware checks, as already planned (D-20261117-sar-vout-only).
4. **Measure the supply and recovery behavior on the board at bring-up.** No silicon change is possible before this shuttle closes.

Nothing in these two items blocks submitting the Nov 28 candidate.
