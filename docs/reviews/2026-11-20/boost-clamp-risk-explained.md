# Why the boost clamp matters: the risk of a stuck boost switch, explained

For: Blake (and anyone new to the power stage). Written 2026-11-25.
Decisions it supports: D-20261120-area-cuts-round2 (the clamp moved to firmware),
D-20261125-wdog-reset (the watchdog now resets to 271 clk).

**The short version.** If firmware ever leaves the boost switch Q3 turned on, the inductor current
climbs by about 1 A every microsecond at 20 V in. With the old watchdog setting it would have
climbed for 82 us, enough to wreck the inductor and the switches. With the new setting the chip
cuts the gates after 5.4 us, so the current rises by at most about 5 A. A comparator on the board
can stop it sooner still. Firmware must clamp the boost duty, and the board must have that
comparator.

## 1. The circuit in one picture

```
  Vin ──[Q1]──┬──── L (22 uH) ────┬──[Q4]── Vout ──┬── Cout (47 uF) ── load
              │                   │                 │
             [Q2]                [Q3]              GND
              │                   │
             GND                 GND
     buck leg (Q1 HS, Q2 LS)   boost leg (Q3 LS, Q4 HS)
```

- Q1..Q4 are MOSFET switches. Our chip drives their gates through uo[1]..uo[4].
- In **buck** mode (Vin above Vout) Q1/Q2 chop Vin down. In **boost** mode (Vin below Vout) Q1
  stays mostly on and Q3/Q4 pump the voltage up.
- **Boost** works in two phases, many times a second (200 kHz, every 5 us):
  1. Q3 on: the inductor is connected straight across Vin (Q1 on, Q3 on). Current through it
     **grows**, storing energy.
  2. Q3 off, Q4 on: the inductor dumps that energy into the output, pushing Vout above Vin.
- The **duty** D is the fraction of each period that Q3 is on. Vout is about Vin / (1 - D).
  D = 0.5 doubles Vin; D = 0.75 multiplies it by 4; D = 0.9 by 10.

## 2. The one equation you need

An inductor resists changes in current. The rule is:

```latex
\frac{dI}{dt} = \frac{V_L}{L}
```

When Q3 is on, the voltage across the inductor is (almost) all of Vin. So the current rises in a
straight line at Vin / L. With L = 22 uH:

| Vin | Current rise rate | In one normal Q3-on time (about 3.75 us at D = 0.75) |
| --- | --- | --- |
| 5 V | 0.23 A per us | +0.85 A |
| 12 V | 0.55 A per us | +2.0 A |
| 20 V | 0.91 A per us | +3.4 A |

In normal operation Q3 turns off every period, so the current rises, then falls, then rises again,
and its average stays at a few amps. **The danger is when Q3 does not turn off.** Then there is no
"falls" phase, and the current keeps climbing in a straight line.

## 3. What actually breaks, and how fast

- **The inductor saturates.** Its core can only hold so much magnetic flux. Past its saturation
  current (for a 22 uH part sized for this board, typically about 4 to 6 A) the inductance
  collapses. Then the current shoots up much faster than Vin / L, limited only by wire and switch
  resistance (about 0.03 ohm here: 20 V / 0.03 ohm would be over 600 A).
- **The switches fail.** MOSFETs have a maximum pulse current and get hot fast. Tens of amps
  through Q1 and Q3 for tens of microseconds can destroy them. A failed switch often fails
  shorted, which makes things worse.
- **The source sees a short.** The USB-C supply or bench supply sees Vin shorted through L, Q1 and
  Q3. A bench supply will current-limit; a USB-PD charger may shut down, or may not react in time.

How far the current gets is just rate x time:

| How long Q3 stays on | Extra current at 5 V | at 12 V | at 20 V | What that means |
| --- | --- | --- | --- | --- |
| 5.4 us (new watchdog limit, 271 clk) | 1.2 A | 3.0 A | 4.9 A | Survivable. About one full-load current on top of the normal 3 A |
| 82 us (old watchdog limit, 4095 clk) | 19 A | 45 A | 74 A | Saturated inductor, likely dead switches |
| Forever (no guard) | grows until something burns or the supply trips | | | |

## 4. How a firmware bug gets there

Since round 2, the chip has no control loop. Firmware computes the duty and writes it to
DUTY_BOOST over SPI. The chip's dpwm then does exactly what the register says:

- **DUTY_BOOST >= PWM_PERIOD** (for example writing 250 or more at the reset period of 250)
  means "Q3 on for the whole period". If firmware keeps writing that, Q3 never turns off.
- **A large but not full duty** (for example 0.9 instead of the 0.75 limit) does not short the
  inductor, but Vout heads for 10 x Vin. That is an over-voltage problem, covered by OVP below.

Typical ways this happens: an integrator in the PI loop winds up, a sign error, a scaling bug
(writing counts in the wrong units), a corrupted SPI write, or firmware crashing right after it
wrote a large duty. The old silicon loop had a hard 0.75 limit in mode_fsm. That block is gone,
so the limit now lives only in firmware.

## 5. The guards, from fastest to slowest

| Guard | Where | How fast | Needs firmware? | Needs the external ADC? |
| --- | --- | --- | --- | --- |
| Board current comparator on `ocp_n` (ui[4]) | board + chip | nanoseconds after the comparator trips: gates forced low combinationally (REQ-gate_safety-04) | no | no |
| Max-on watchdog (WDOG_MAX) | chip, gate_safety | after WDOG_MAX + 1 clk of Q1 or Q3 high: now 5.4 us | no (with the new reset value) | no |
| Digital OCP on EXT_I (OCP_LIM) | chip, protect | 2 ADC frames in a row: 10 to 15 us | to set OCP_LIM | yes |
| Digital OVP on EXT_V (OVP_LIM) | chip, protect | 10 to 15 us after Vout crosses the limit | to set OVP_LIM | yes |
| Firmware duty clamp | firmware | before the bad value is ever written | yes | no |

Every one of these, once it trips, latches a fault: the gates stay off and CTRL.enable drops
until firmware clears the fault and re-enters the unlock key. The chip cannot clear it on its own.

What changed with D-20261125-wdog-reset: before, the watchdog only helped if firmware remembered
to lower WDOG_MAX. A firmware that forgot, or crashed early, had an 82 us watchdog, which is too
late. Now the chip comes out of reset with the 5.4 us limit, so the guard works even before
firmware runs.

## 6. Why 271 clk and not lower

- The watchdog counts how long Q1 or Q3 stays high **without a break**. In a normal period the
  gate goes low at least once, which restarts the count.
- At the reset period (250 clk) the longest normal high time is 249 clk. The limit has to be above
  that, or normal operation would trip it.
- The register keeps only bits 11:4, so the limit moves in steps of 16 clk: 255 clk would be the
  tightest value above one period. 271 clk leaves 22 clk of margin.
- **If firmware lengthens the PWM period** (light-load frequency reduction in power-system.md),
  it must raise WDOG_MAX **first**. WDOG_MAX is locked while the outputs are enabled, so the order
  is: write the LOCK key, write the new WDOG_MAX, then write the new PWM_PERIOD.

## 7. What firmware must do (checklist)

1. **Clamp in one place.** One function writes DUTY_BOOST, and it clamps to 0.75 x PWM_PERIOD
   (187 counts at the 250 reset period). Clamp DUTY_BUCK below the period too (for example 0.95).
   Nothing else writes those registers.
2. **Set the guards before enabling.** OVP_LIM, OCP_LIM and DEADTIME first. Leave WDOG_MAX at its
   271 clk reset unless the period changes. Then the unlock key, then CTRL.enable.
3. **Sanity-check the measurements.** If EXT_V stops changing, or reads full scale, stop
   switching. OVP and OCP depend on the external ADC.
4. **On any fault, stay off.** Read STATUS, log it, and do not re-enable automatically in a loop.

## 8. What the board must have

From docs/power-system.md, Safety, and now essential rather than nice to have:

- The latching hardware over-current comparator, wired to `ocp_n` (ui[4]). It is the only guard
  faster than a microsecond.
- An inductor rated for at least about 8 A of saturation current, or a comparator threshold set
  well below the inductor's rating, so a 5.4 us watchdog trip stays survivable at 20 V.
- The input fuse, and a current-limited bench supply for bring-up.

## 9. Glossary

- **Duty (D):** fraction of each PWM period that the active switch is on.
- **PWM period:** one switching cycle; 250 clk = 5 us at 50 MHz (200 kHz).
- **Saturation current:** the current above which an inductor's core can't store more flux and
  its inductance drops sharply.
- **Latching fault:** once set, it stays set until software clears it, even if the cause goes away.
- **Combinational:** acts directly through logic gates, with no clock edge needed (nanoseconds).
- **clk:** one cycle of the chip's 50 MHz clock, 20 ns.
