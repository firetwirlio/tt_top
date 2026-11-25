# Contract: sar_if

Status: **draft** (agent, Opus 5.5, 2026-11-17; revised 2026-11-18 for D-20261118-sar-handshake). Needs Blake's approval. The code mapping is pending Calvin's confirmation (see Questions).
Machine-readable copy: `sar_if.yaml`.
Sources: D-20261118-sar-handshake (the authority for this block; it supersedes the clocking in D-20261117-sar-vout-only), D-20261118-area-cuts (SAR_I removed), docs/architecture.md "SAR interface", D-20261109-floorplan-budget; regmap ADC_CFG (sample_point, sar_div, ch_en), SAR_V.

Runs one on-chip SAR conversion of channel 0 (Vout, ua[0]) per PWM period and captures the 8-bit result. The core drives the SAR's CKS as `sar_clk`: a registered data output that idles high (the SAR samples) and goes low once per `sample_strobe` for `T_LOW` clk (the SAR converts). `sar_start` (the SAR's ENABLE) is a level held high while conversions are enabled. No core flip-flop is clocked by `sar_clk`, so there is still one clock domain. Channel 1 is not converted.

## Interface
| Port | Dir | Width | Description |
|---|---|---|---|
| clk, rst_n | in | 1 each | |
| sample_strobe | in | 1 | One-clk strobe from dpwm at ADC_CFG.sample_point |
| ch_en0 | in | 1 | ADC_CFG.ch_en[0]; 0 = no conversions |
| sar_div | in | 4 | ADC_CFG.sar_div; sets T_LOW, sampled at the accepted `sample_strobe` |
| sar_start | out | 1 | To the SAR ENABLE. Registered level: 1 while `ch_en0` = 1 and out of reset |
| sar_clk | out | 1 | To the SAR CKS. Registered, idles high, one low pulse of T_LOW clk per accepted `sample_strobe` |
| sar_ch | out | 1 | Constant 0 (Vout) |
| sar_done_raw | in | 1 | SAR DONE, async to clk |
| sar_data_raw | in | 8 | SAR D<7:0>, async to clk. Raw code: two's complement, falls as the voltage rises |
| sar_code | out | 8 | Latest captured code, unsigned, rises with voltage (SAR_V register) |
| sar_valid | out | 1 | One-clk strobe when `sar_code` takes a new value |

Generics:
- `CODE_XOR` (8 bits, default 0x7F): `sar_code = synced sar_data_raw XOR CODE_XOR`. 0x7F inverts the order (NOT) and flips the MSB (signed to unsigned), per D-20261118-sar-handshake decision 4. **Pending Calvin's confirmation with two measured points.** If he corrects it, only this generic changes (in core_top), with no RTL change in sar_if.
- `SAR_TIMEOUT` (default 64 clk): how long to wait for DONE, counted from the first clk of the low phase. Must be >= T_LOW max (46) + 8; the default leaves 18 clk of margin at sar_div = 15.

Timing: `T_LOW` = 16 + 2 * sar_div clk (320 ns at reset, 920 ns max at 50 MHz). The SAR needs >= about 260 ns low (13 clk), so every sar_div value is legal. One low pulse per PWM period keeps `sar_clk` far below its 4 MHz maximum (see Q4).

States: the block is **busy** from an accepted `sample_strobe` until both (a) the low phase has ended and (b) a capture or timeout has happened. Otherwise it is **idle**.

- Clock/reset: in reset, `sar_start` = 0, `sar_clk` = 1, `sar_code` = 0 and `sar_valid` = 0, and the block is idle.
- Latency: `sar_clk` falls on the clk after the accepted `sample_strobe`. `sar_valid` follows the rising edge of `sar_done_raw` by at most 4 clk (2-FF synchronizer, edge detect, capture).
- Register fields used: ADC_CFG.ch_en[0], ADC_CFG.sar_div. ADC_CFG.ch_en[1] is a no-op.

## Requirements
| ID | Requirement | Limit |
|---|---|---|
| REQ-sar_if-01 | `sar_done_raw` and every bit of `sar_data_raw` pass through a 2-FF synchronizer before any use. | 2 FF each |
| REQ-sar_if-02 | With `ch_en0` = 1 and the block idle, `sample_strobe` makes `sar_clk` go low on the next clk and stay low for exactly T_LOW = 16 + 2*sar_div clk (sar_div as sampled at the strobe), then return high. A `sample_strobe` while busy is ignored. With `ch_en0` = 0, `sar_clk` stays 1. Tested for all 16 sar_div values. | +-0 clk; 0 extra pulses |
| REQ-sar_if-03 | Condition: `sar_data_raw` is valid no later than the rising edge of `sar_done_raw` and stays stable until the next `sar_clk` falling edge. Then, on the first rising edge of the synchronized DONE while busy, `sar_code` = that data XOR CODE_XOR and `sar_valid` pulses once, within 4 clk of the `sar_done_raw` rising edge. A DONE rising edge while idle is ignored. Tested with 1000 random codes and random DONE delays of 1 to SAR_TIMEOUT-5 clk after `sar_clk` falls, with DONE falling either when `sar_clk` returns high or just before the next low phase. | 0 errors; <= 4 clk |
| REQ-sar_if-04 | If the synchronized DONE shows no rising edge within SAR_TIMEOUT clk of `sar_clk` falling, the block goes idle once the low phase has ended. This includes DONE stuck high or stuck low. There is no `sar_valid`, `sar_code` is unchanged and no fault or status bit is set. The next `sample_strobe` starts a new conversion. | 0 hangs |
| REQ-sar_if-05 | `sar_ch` = 0 at all times, including reset. | 0 violations |
| REQ-sar_if-06 | `sar_code` changes only together with a `sar_valid` strobe. | 0 violations |
| REQ-sar_if-07 | `sar_start` = 0 in reset and = `ch_en0` (registered, 1 clk) afterwards. It does not pulse with conversions. | +-0 clk; 0 violations |
| REQ-sar_if-08 | `sar_clk` and `sar_start` come straight from flip-flops (no logic after the register), and `sar_clk` = 1 in reset and whenever no low phase is running, including after `ch_en0` falls. A low phase already running when `ch_en0` falls completes its T_LOW. | 0 violations |
| REQ-sar_if-09 | Code mapping. With CODE_XOR = 0x7F, raw 0x7F gives `sar_code` 0x00, raw 0x80 gives 0xFF, raw 0x00 gives 0x7F and raw 0xFF gives 0x80, and a higher raw two's complement value always gives a lower `sar_code`. The mapping follows the generic: rerun with CODE_XOR = 0x00 and 0xFF, `sar_code` = raw XOR CODE_XOR for all 256 raw codes. | 0 errors |

REQ-01, 04, 05 and 06 keep their meaning. REQ-02 (conversion start) now means the `sar_clk` low pulse instead of a `sar_start` pulse, and REQ-03 adds the XOR mapping and the busy condition. REQ-07 to 09 are new.

## Out of scope
- The SAR macro, its mux and reference (Calvin).
- Channel 1 (Iout) conversion. Iout comes from the external ADC (spi_master).
- Normalizing the code to 12 bits (adc_sel was removed 11-20; firmware reads SAR_V as 8 bits).
- SAR offset and gain calibration, the input range and the cold-corner error at 1.5 to 1.65 V (board divider, firmware; issue #18).
- A median filter (dropped for area, D-20261118-sar-handshake).

## Questions (2026-11-18)
- Q4 (proposed). No minimum sampling (high) time is enforced between low pulses. Strobes come once per PWM period P, so with P > SAR_TIMEOUT every strobe is accepted and the high phase is P - T_LOW clk (>= 204 clk at P = 250). Only a PWM_PERIOD below about 64 clk could shorten it, and such periods are outside the plan. Accept for rev A?
- Q5 (Calvin, on issue #6). Confirm `sar_code = raw XOR 0x7F` with two measured points. A correction is a CODE_XOR change in core_top only.
- Q6 (Calvin). Does `sar_done` fall when `sar_clk` returns high? REQ-03 is written to pass either way, as long as DONE is low at some point before the next DONE rising edge (otherwise REQ-04's timeout applies).

## Answered questions
- 11-18 (D-20261118-sar-handshake): Q1 (ENABLE is a level, held high) and Q2 (data latched on DONE rising, stable until the next conversion) are answered by Calvin's handoff. The `START_W` generic is removed.
- Q3 (Blake, 11-17): a timeout only skips that period's sample, with no fault or status bit.
