# Contract: spi_master

Status: **approved** (Blake, 2026-11-25). History: agent, Opus 5.5, 2026-11-17.
Machine-readable copy: `spi_master.yaml`.
Sources: D-20261117-sar-vout-only (CC closes on the external ADC), docs/architecture.md "Pin map" (ui[3], uo[5], uo[6], uio[0]), docs/plan/plan-revA.md (12-bit SPI ext ADC model), docs/power-system.md (external 4-channel 12-bit SPI ADC); regmap EXT_V, EXT_I.

Reads the external ADC once per PWM period: channel 0 = Vout and channel 1 = Iout, in one chip-select window. All timing comes from clk enables. There is no SCLK clock domain.

## ADC framing (proposed: TI ADC124S101 / ADC122S101 class)
This is the simplest common 12-bit multi-channel SPI ADC framing. The HIL `ext_adc_model` must implement the same framing.
- SCLK idles high. CS_N low starts a conversion. Each conversion is a 16-SCLK word.
- The ADC samples DIN (our MOSI) on SCLK rising edges. In each word, DIN bits 13..11 (ADD2..0, MSB first, bit 15 first) select the channel for the **next** word. All other DIN bits are 0.
- The ADC drives DOUT (our MISO) on SCLK falling edges, and the first bit on the CS_N falling edge. Each word is 4 leading zeros then D11..D0, for the channel addressed in the previous word.
- Per period, the core sends two words in one CS_N-low window (32 SCLK). Word 1 has ADD = 1, word 2 has ADD = 0. Word 1 therefore returns channel 0 (Vout, addressed by the previous period's word 2, or by the power-up default ADD = 0). Word 2 returns channel 1 (Iout).

## Interface
| Port | Dir | Width | Description |
|---|---|---|---|
| clk, rst_n | in | 1 each | |
| sample_strobe | in | 1 | One-clk strobe from dpwm; starts a frame |
| miso_raw | in | 1 | ui[3] ext_adc_miso, async |
| sclk | out | 1 | uo[5] ext_adc_sclk, registered |
| cs_n | out | 1 | uo[6] ext_adc_cs_n, registered |
| mosi | out | 1 | uio[0] ext_adc_mosi, registered |
| ext_v | out | 12 | Latest channel 0 code (EXT_V) |
| ext_i | out | 12 | Latest channel 1 code (EXT_I) |
| ext_valid | out | 1 | One-clk strobe when `ext_v` and `ext_i` update |

Generic: `DIV` (SCLK half-period in clk), default 3. That gives SCLK = clk/6 = 8.33 MHz at 50 MHz, inside the ADC124S101's 8 to 16 MHz range. A frame takes about 200 clk, so with sample_point 125 and period 250 the pair is ready about 325 clk after the period starts. That is inside the 2-period loop delay the model was tuned for.

- Clock/reset: in reset, `cs_n` = 1, `sclk` = 1, `mosi` = 0, `ext_v` = `ext_i` = 0, and `ext_valid` = 0.
- Latency: `ext_valid` comes within 4 clk after `cs_n` rises.
- Register fields used: EXT_V.code, EXT_I.code (read-only views of `ext_v`, `ext_i`).

## Requirements
| ID | Requirement | Limit |
|---|---|---|
| REQ-spi_master-01 | `miso_raw` passes through a 2-FF synchronizer before any use. | 2 FF |
| REQ-spi_master-02 | When idle, `sample_strobe` starts a frame: `cs_n` falls within 2 clk. A `sample_strobe` during a frame is ignored. | <= 2 clk; 0 extra frames |
| REQ-spi_master-03 | A frame is exactly 32 SCLK cycles while `cs_n` = 0. SCLK has period 2*DIV clk, with DIV clk low then DIV clk high. `cs_n` falls >= DIV clk before the first SCLK falling edge and rises >= DIV clk after the last rising edge. `sclk` = 1 whenever `cs_n` = 1. | +-0 clk |
| REQ-spi_master-04 | MOSI carries word 1 = 0x0800 then word 2 = 0x0000, MSB first. It changes only on SCLK falling edges, so it is stable for >= DIV-1 clk around each rising edge. | 0 bit errors |
| REQ-spi_master-05 | With an ADC model that changes DOUT 0 to 2 clk (0 to 40 ns) after each SCLK falling edge (the first bit after `cs_n` falls), `ext_v` = word 1 bits 11..0 and `ext_i` = word 2 bits 11..0. The leading 4 bits of each word are ignored. Tested with 1000 random code pairs and random DOUT delays. | 0 errors |
| REQ-spi_master-06 | `ext_v` and `ext_i` update in the same clk, together with one `ext_valid` strobe, within 4 clk after `cs_n` rises. They hold their value at all other times. | <= 4 clk; 0 torn updates |

## Out of scope
- Channels 2 and 3 of a 4-channel part (Vin, Iin for efficiency): not read in rev A.
- Fault checks (protect, which reads ext_v / ext_i directly since 11-20).
- ADC power-up or reset sequencing (the ADC124S101 needs none).

## Answered questions (Blake, 2026-11-17: all as proposed)
- Q1/Q2: TI ADC124S101/ADC122S101 framing; ext ch0 = Vout, ch1 = Iout. The board must use a pin-compatible part.
- Q3/Q4: as proposed.

### Original questions
- Q1. External ADC part: which one is on the HIL plan and the power board? This contract assumes TI ADC124S101 (4-ch) or ADC122S101 (2-ch) framing: 16-SCLK words, ADD in DIN bits 13..11, 4 leading zeros, next-channel addressing, SCLK 8 to 16 MHz. A different part changes REQ-03 to REQ-05. power-system.md lists the part as open.
- Q2. Board channel map: the contract assumes ext ADC channel 0 (ADD 0) = Vout sense and channel 1 (ADD 1) = Iout sense. Confirm.
- Q3. Proposed: one CS_N-low window of 32 SCLK for both words (the ADC124S101 allows continuous conversion with CS_N low). The alternative is two 16-SCLK frames with CS_N high between them. Confirm against the chosen part.
- Q4. Proposed: the ext ADC frame runs every period whether or not the gates are enabled, so Vout and Iout stay readable over SPI while the stage is off. No register enables it.
