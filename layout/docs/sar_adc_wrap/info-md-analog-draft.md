# Draft: analog sections for tt/docs/info.md

Calvin's parts of the Tiny Tapeout project description, for Blake to merge into tt/docs/info.md during `make export` (agents don't edit tt/). Blake adds the overview, the
digital and register sections, and the pinout table for ui/uo/uio. The headings follow
the usual TT info.md layout ("How it works", "How to test", "External hardware").

---

## How it works: on-chip ADC

The chip measures the supply's output voltage with its own 8-bit successive-approximation
(SAR) ADC, built in the analog part of the tile. The digital controller uses that reading to
regulate the output.

- **Input:** `ua[0]` takes the output voltage, scaled down by a resistor divider on the board.
  `ua[1]` is wired to a second input of the ADC's front-end switch but is not used in this
  version. The controller always selects `ua[0]`.
- **Range:** about 0.7 V to 1.75 V on `ua[0]`. The board divider is chosen so the normal
  operating range lands between about 0.7 V and 1.45 V, which keeps the readings accurate
  at all temperatures. That works out to about 88 codes per volt and about 6.4 usable bits.
- **Reference:** an on-chip resistor divider makes about 1.19 V from the 1.8 V supply,
  filtered by a ~5 pF capacitor. No external reference is needed.
- **Timing:** the controller samples once per PWM period. It holds the ADC clock high to
  sample, then low for at least 320 ns to convert. A conversion takes about 50 ns.
- **Code:** the raw ADC code falls as the voltage rises (two's complement). The digital side
  converts it to an unsigned code that rises with voltage (`raw XOR 0x7F`). For example,
  0.8 V reads about 92 and 1.6 V about 163.

## How to test: ADC

1. Power the board and enable the chip. Leave the power stage off, so only the ADC runs.
2. Apply a known DC voltage between 0.7 V and 1.45 V to `ua[0]`, either from a bench supply
   through a 1 kΩ series resistor or from the board's Vout divider.
3. Read the latest ADC code over SPI (register SAR_V).
4. Step the voltage in 0.1 V steps and check that the code rises by about 9 per step and
   moves smoothly, with no jumps.
5. Optional: sweep 0.6-1.8 V to see where the range compresses at both ends.

## External hardware

- Divider from the supply output to `ua[0]`. Choose it so the highest operating Vout gives
  about 1.45 V at the pin. Keep the divider's output impedance at 50 kΩ or lower. In
  simulation (typical corner, 1.7 µs sample window), 100 kΩ still reads within 1 code of an
  ideal source, but 1 MΩ is off by up to 19 codes. Choose any shunt capacitor from the
  allowable measurement delay as well as the acquisition-charge requirement. At 50 kΩ,
  1 nF gives a 50 µs time constant and 100 nF gives 5 ms. The latter takes about 23 ms
  to reach 99% of a voltage step. In a typical-corner extracted test with this 50 kΩ and
  100 nF combination, all seven 5 µs-spaced conversions returned code 93 as the applied
  source moved between 0.70 and 1.60 V. Check the actual component values, voltage slew
  rate and protection latency when using SAR feedback. [Extraction replay and measured
  conversions](https://github.com/firetwirlio/tt_top/pull/46)
- `ua[1]`: leave unconnected, or tie it to ground through 10 kΩ.

## Credits

The ADC core and its sample-clock block come from
[tt06-sar](https://github.com/wulffern/tt06-sar) by Carsten Wulff
(commit b4ed33a, Apache-2.0 license). We added the front-end switch, the on-chip reference
and the wrapper, and adapted the layout to this tile.
