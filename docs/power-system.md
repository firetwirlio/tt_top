# Option B Power System, rev A: HIL Plant Baseline + Post-Tapeout Board

Rev A, 2026-10-28. Replaces the 10-19 draft. Part 1 is needed **now** (the HIL plant model uses these numbers). Part 2 is the power board, built **after tapeout**.

## Part 1: HIL plant baseline (pre-tapeout)

### Operating range
- Vin 5-20 V (USB-C PD contracts 5/9/15/20 V)
- Vout 0-15 V, Iout 0-3 A, CV/CC
- fsw 200 kHz, controller clock 50 MHz (250 counts per period)

### Component baseline (proposed; Python model may tune)
| Item | Value | Check (Python) |
|---|---|---|
| L | 22 uH | buck 20->12 V: ripple 1.09 A (36% of 3 A); boost 5->15 V: 0.76 A |
| Cout | 47 uF (+ ESR param) | buck 20->12 V ripple ~14.5 mV |
| LC resonance | ~4.9 kHz | |
| Boost RHP zero | ~13 kHz at 5->15 V, 0.9 A | CV crossover in boost ~2-3 kHz max |

### Sense scaling
| ADC | V LSB (15 V FS) | I LSB (3 A FS) |
|---|---|---|
| 8-bit SAR | 58.6 mV | 11.7 mA |
| 10-bit | 14.6 mV | 2.9 mA |
| 12-bit external | 3.7 mV | 0.7 mA |
- DPWM step in buck at Vin=20 V is 80 mV (> 8-bit LSB), so DPWM dither is required; 4-bit dither gives 5 mV.
- The sense front end must map 0-15 V and 0-3 A into the SAR's valid input range (tt06-sar reportedly > ~0.6 V; Calvin confirms).

### HIL scenarios (each scored against contract limits)
Start-up / soft-start into no load and full load; Vin sweep 5->20->5 V at fixed Vout (mode transitions); load steps 10%->90%->10%; CV->CC crossover by stepping load resistance; short circuit and recovery; OVP/OCP trip and clear; kill-pin response; ADC sweep (6-12 bits, latency, offset/gain error, noise).

## Part 2: Power board (post-tapeout, Dec-May)

### Targets
- Output 0-15 V, up to 3 A, CV/CC. Input: USB-C PD sink (60 W charger covers 15 V / 3 A). Bring-up on a current-limited bench supply first.
- Lower PD contracts can't supply full power: firmware lowers ISET from the negotiated contract (no third RTL loop).

### Power budget (~90% efficiency)
| PD contract | Max Pout | Max Iout at 15 V |
|---|---|---|
| 5 V / 3 A | ~14 W | ~0.9 A |
| 9 V / 3 A | ~24 W | ~1.6 A |
| 15 V / 3 A | ~40 W | ~2.7 A |
| 20 V / 3 A | ~54 W | ~3.6 A |

### Safety (required; the chip can't guarantee its pins)
- Gate drivers with hardware HS/LS interlock and pull-down defaults
- Per-gate max-on-time / missing-pulse watchdog on the board
- Gates enabled only by a separate MCU enable, never before our project is selected and out of reset
- Latching hardware OCP, independent of the chip
- Series R + clamp diodes on every ua sense line
- Input fuse

### PD partitioning
PD protocol stays off-chip: a sink IC, or a PHY (e.g. FUSB302) run by the board MCU. PD source/PPS output is a later board revision.

### Efficiency work (firmware, using chip registers)
Live efficiency from the external ADC (Vin, Iin, Vout, Iout); dead-time and fsw tuning through DEADTIME and PWM_PERIOD; light-load fsw reduction. All firmware; nothing extra in silicon.

### Open (post-tapeout)
Board MCU (demo-board RP2040 vs separate MCU), PD sink part, external 4-channel 12-bit SPI ADC part, budget.
