# Contract: sar_if

Status: **draft** (agent, Opus 5.5, 2026-11-17). Needs Blake's approval. The SAR handshake timing also needs Calvin.
Machine-readable copy: `sar_if.yaml`.
Sources: D-20261117-sar-vout-only (the authority for this block), docs/architecture.md "SAR interface", D-20261109-floorplan-budget (the core captures `D<7:0>` on DONE); regmap ADC_CFG, SAR_V, SAR_I.

Starts one on-chip SAR conversion of channel 0 (Vout, ua[0]) per PWM period and captures the 8-bit result. The tt06 clock block times the SAR itself. The core drives only `sar_start` (the clock block's ENABLE) and never generates a SAR clock. Channel 1 is not converted in rev A.

## Interface
| Port | Dir | Width | Description |
|---|---|---|---|
| clk, rst_n | in | 1 each | |
| sample_strobe | in | 1 | One-clk strobe from dpwm at ADC_CFG.sample_point |
| ch_en0 | in | 1 | ADC_CFG.ch_en[0]; 0 = no conversions |
| sar_start | out | 1 | To the SAR clock block's ENABLE; high for `START_W` clk per conversion, registered |
| sar_ch | out | 1 | Constant 0 (Vout) |
| sar_done_raw | in | 1 | SAR DONE, async to clk |
| sar_data_raw | in | 8 | SAR D<7:0>, async to clk; stable while DONE is high |
| sar_code | out | 8 | Latest captured code (SAR_V register) |
| sar_valid | out | 1 | One-clk strobe when `sar_code` takes a new value |

Generics:
- `START_W`: sar_start width in clk. Default 1, per architecture.md ("one-clk pulse").
- `SAR_TIMEOUT`: clk to wait for DONE. Default 64. tt06-sar converts in about 13 clk at 50 MHz.

- Clock/reset: in reset, `sar_start` = 0, `sar_code` = 0 and `sar_valid` = 0.
- Latency: `sar_valid` follows the rising edge of `sar_done_raw` by at most 4 clk (2-FF synchronizer, edge detect, capture).
- Register fields used: ADC_CFG.ch_en[0]. ADC_CFG.sar_div and ADC_CFG.ch_en[1] are no-ops (D-20261117-sar-vout-only). SAR_I reads 0 (core_top).

## Requirements
| ID | Requirement | Limit |
|---|---|---|
| REQ-sar_if-01 | `sar_done_raw` and every bit of `sar_data_raw` pass through a 2-FF synchronizer before any use. | 2 FF each |
| REQ-sar_if-02 | With `ch_en0` = 1 and the block idle, `sample_strobe` raises `sar_start` on the next clk for exactly `START_W` clk. A `sample_strobe` while a conversion is pending (started, with no capture or timeout yet) is ignored. With `ch_en0` = 0, `sar_start` stays 0. | +-0 clk; 0 extra starts |
| REQ-sar_if-03 | Condition: `sar_data_raw` is valid no later than the rising edge of `sar_done_raw` and stays stable while `sar_done_raw` is high, which lasts >= 3 clk. Then `sar_code` takes that value and `sar_valid` pulses once, within 4 clk of the DONE rising edge. Tested with 1000 random codes and random DONE delays of 1 to SAR_TIMEOUT-5 clk after `sar_start`. | 0 errors; <= 4 clk |
| REQ-sar_if-04 | If the synchronized DONE shows no rising edge within `SAR_TIMEOUT` clk of `sar_start` rising, the block returns to idle. This includes DONE stuck high or stuck low. There is no `sar_valid` and `sar_code` is unchanged. The next `sample_strobe` starts a new conversion. | 0 hangs |
| REQ-sar_if-05 | `sar_ch` = 0 at all times, including reset. | 0 violations |
| REQ-sar_if-06 | `sar_code` changes only together with a `sar_valid` strobe. | 0 violations |

## Out of scope
- The SAR macro, its clock block, mux and reference (Calvin).
- Channel 1 (Iout) conversion. The CC loop uses the external ADC (spi_master, adc_sel).
- Normalizing the code to 12 bits, and source selection (adc_sel).
- SAR offset and gain calibration, and the SAR's 0.6 to 1.8 V input range (board front end, firmware).

## Questions (2026-11-17)
- Q1/Q2: asked Calvin on issue #6. Build with the proposed defaults (START_W generic = 1, DONE >= 3 clk) until he answers; the port list doesn't change either way.
- Q3: accepted as proposed (Blake).

### Original questions
- Q1 (Calvin). What does SUNSAR_CAPT8B_CV's ENABLE need: a rising edge, a minimum high time, or a level held until DONE? Proposed: a pulse `START_W` clk wide, default 1 clk (20 ns), per architecture.md. If it needs a level, `START_W` goes up or the pulse is held until capture. The port list doesn't change.
- Q2 (Calvin). Does DONE go low by itself before the next ENABLE, and is D<7:0> stable for the whole time DONE is high? REQ-03 assumes DONE is high for >= 3 clk with stable data. REQ-04 covers DONE stuck high.
- Q3. Proposed: a timeout (REQ-04) only skips that period's sample. It latches no fault and sets no status bit. adc_sel then issues no pair that period, so the loop holds its last output. A dead SAR would freeze CV, but OVP wouldn't trip (it sees the same code). Accept this for rev A?
