# Proposed SAR data settling envelope

**Status:** Proposed addition to REQ-sar_if-03. Blake and Calvin own approval.

The current draft assumes the data are stable by the rising edge of DONE. The macro latches its output word on DONE. In a macro-only SKY130A extraction at 1.8 V, the final toggling data bit crossed half-supply after DONE. The 10-point input sweep covered 0.70–1.65 V.

| Process and temperature | Observed final bit lag |
|---|---|
| Typical, 27 °C | 0.469–0.561 ns |
| Fast, −40 °C | 0.326–0.394 ns |
| Slow, 125 °C | 0.676–0.761 ns |

These measurements used the SAR GDS at analog revision `190a938` (SHA-256 `dd17196e08ceed7b478e13d767f592d9c0e9b53c75e625c74904634432573970`), 320 ns conversion clock low, 5 µs between conversions, and 50% VDD thresholds. The slow-corner range uses the tighter integration run.

**Proposed simulation assumption.** At the `sar_if` raw inputs, allow individual data bits to settle as late as 1 ns after the rising edge of DONE and hold the word through capture. Keep the draft’s DONE synchronization, output mapping and four-clock capture deadline. The 1 ns value rounds up the sampled macro observations for a regression at 50 MHz. It is a candidate input to verification.

**Digital regression.** Run `make sar-settling` with GHDL on PATH. The probe alternates 0x5A and 0xA5, reverses the order of individual bit transitions, and staggers them from DONE to the requested maximum data lag. The target runs the original 1.00 ns sweep and a separate 1.10 ns sensitivity sweep. The latter rounds up the 1.070 ns maximum observed at SS, 100 °C and 1.60 V in the 2026-11-28 macro extraction replay. It sweeps DONE around the entire 20 ns clock period in 1 ps increments, including cases where data crosses the next clock edge. Each conversion must publish one valid cycle and the complete transformed word within four clocks. Each sweep reports 40,000 conversions under its own check name. Coincident transitions follow the HDL simulator’s event ordering.

**Recorded result (digital candidate c9d9b89).** GHDL 6.0.0 passed all 40,000 conversions. As a sensitivity check, a disposable copy captured the synchronized data one clock earlier. It produced a torn or stale word with DONE 0.999 ns before a rising clock edge (phase 19,001 ps, forward bit order).

**Physical closure.** The macro result excludes external routing and receiver load. Before approving a physical bound, characterize earlier/later data and DONE arrivals at the synchronizer input pins across the agreed process, supply, temperature and load range. Include path skew, setup/hold aperture and uncertainty, and review synchronizer implementation and metastability reliability separately. Assign any routed limit and signoff disposition through the normal contract review.
