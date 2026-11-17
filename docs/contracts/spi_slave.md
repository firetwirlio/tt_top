# Contract: spi_slave

Status: **approved** (Blake, 2026-11-17). Drafted by agent (Opus 5.5, 2026-10-28). Open questions taken as proposed. A change now needs a decision record.
Machine-readable copy: `spi_slave.yaml`.
Sources: docs/architecture.md "SPI register interface", "Pin map", "Block diagram" (SPI slave oversampled, SCLK <= clk/4).

Host register access over SPI. It oversamples SCLK/CS_N/MOSI in the clk domain (no SCLK clock domain), decodes the 24-bit frame and hands one read or write to the regfile.

## Interface
| Port | Dir | Width | Description |
|---|---|---|---|
| clk | in | 1 | TT clock |
| rst_n | in | 1 | Reset, active low |
| sclk_raw, cs_n_raw, mosi_raw | in | 1 each | ui[0], ui[1], ui[2], async |
| miso | out | 1 | uo[0] |
| wr_en | out | 1 | One-clk strobe: write `wr_data` to `addr` |
| rd_en | out | 1 | One-clk strobe: `addr` is being read; `rd_data` is sampled on the next clk |
| addr | out | 7 | Register address |
| wr_data | out | 16 | Write data |
| rd_data | in | 16 | Read data from the regfile, valid 1 clk after `rd_en` |

Frame (mode 0, MSB first, CS_N low for the whole frame): bit 23 R/W (1 = read, proposed), bits 22:16 address, bits 15:0 data. For a read, the slave shifts `rd_data` out on MISO during bits 15:0 of the same frame.

## Requirements
| ID | Requirement | Limit |
|---|---|---|
| REQ-spi_slave-01 | sclk_raw, cs_n_raw and mosi_raw pass through 2-FF synchronizers before any use. | 2 FF each |
| REQ-spi_slave-02 | A write frame (bit 23 = 0) with SCLK <= clk/4 produces exactly one `wr_en` strobe with the frame's `addr` and `wr_data`, after the 24th rising SCLK edge and before CS_N rises. | 1 strobe, <= 6 clk after the 24th edge |
| REQ-spi_slave-03 | A read frame (bit 23 = 1) produces one `rd_en` after the 8th rising SCLK edge. MISO presents `rd_data[15]` before the 9th rising edge and each next bit before each next rising edge, MSB first. | all 16 bits correct |
| REQ-spi_slave-04 | A frame with fewer than 24 rising SCLK edges before CS_N rises issues no `wr_en`. (A read frame's `rd_en` at edge 8 is allowed.) | 0 writes |
| REQ-spi_slave-05 | A frame with more than 24 edges issues the write once (on the 24th edge) and ignores the rest until CS_N rises. | 1 strobe |
| REQ-spi_slave-06 | CS_N rising mid-frame resets the bit counter; the next frame decodes correctly. | 0 errors |
| REQ-spi_slave-07 | MISO is low while CS_N is high. | 0 violations |
| REQ-spi_slave-08 | Back-to-back frames with CS_N high for >= 4 clk between them all decode correctly. | 0 errors over 1000 random frames |
| REQ-spi_slave-09 | During reset no strobe is issued, and the first frame after reset decodes correctly. | 0 errors |

## Out of scope
- Register behaviour (access types, shadowing, lock, W1C): regfile.
- SPI modes other than 0, burst transfers, CRC (cut from silicon in plan-revA).

## Open questions for the approver
- Q1. R/W polarity: bit 23 = 1 for read (proposed) or for write? architecture.md doesn't say.
- Q2. Max SCLK: clk/4 = 12.5 MHz at 50 MHz. Is that enough for the board MCU, and should REQ-02/03 be tested at exactly clk/4 or with margin (proposed: clk/4 and clk/5 with random phase)?
- Q3. REQ-04: is a read strobe at edge 8 of a frame that is later cut short acceptable? Proposed yes: reads have no side effects (W1C happens on writes).
