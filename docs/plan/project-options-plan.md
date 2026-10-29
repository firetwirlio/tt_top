# Tiny Tapeout TTSKY26d: Project Options Plan

Oct 20, 2026 · @Blake

## At a glance

Option A-plus, the secure power monitor, is the recommended pitch for this shuttle. It fits Blake's 20 h/week cap at about 90 hours with AI help, with room for ski season. It also adds closed-loop RTL and an end-use story to A's analog. No option is final yet: every idea below is still under review before the decision. The shuttle closes on Nov 30 and the internal submit target is Nov 25.

Each option section below covers four things: the pitch, a block sketch, a module spec table, and a week-by-week schedule with risks for Blake and Calvin.

| Option | One-line pitch | Blake RTL load | Calvin analog load | 6-week risk | Blake career fit (power / FPGA) | Calvin career fit (analog layout) | Analog pins | External hardware |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| **A-plus. Secure power monitor (recommended)** | Sigma-delta metering, power-limit PWM loop, PUF-signed readings | Medium | Medium | Low-medium | High: metering, control loop, security | High: integrator, comparator, custom PUF cell on silicon | 1-2 | Small load + RC test board |
| **B. USB-C PD bench PSU (main)** | Digital buck-boost controller, CV/CC, on-chip SAR feedback, self-optimizing efficiency | High | Medium-high (adapt SAR + delay line) | Medium | Very high | High: SAR ADC + delay line layout, mixed-signal integration, ADC measured on silicon | 2 | Power stage board, PD sink, external ADC |
| D. 8-phase buck (possible) | GPU-style multiphase VRM controller with current balancing and phase shedding | Very high | Low-medium (window comparator) | Medium | Very high | Medium: comparators plus full-chip integration and signoff, little custom layout | 1-2 | 3-phase board + external 8-ch ADC |
| A. Sigma-delta + PUF (baseline) | Mixed-signal ADC plus hardware-security PUF, custom vs std-cell comparison | Medium | Medium | Low-medium | Low-medium | High: integrator, comparator, custom matched PUF cell compared with std cells on silicon | 1-2 | Small RC/test board |
| C. SerDes transceiver (parked) | Serial link with 8b/10b, PRBS, digital CDR, on-chip loopback | Medium-high | High | High | Medium | High but risky: high-speed driver, sampler, multi-phase clock generator | 0-2 | FPGA only |

Some terms used throughout:

- **CV/CC** is constant voltage / constant current.
- **SAR** is successive-approximation-register ADC (analog-to-digital converter).
- **PD** is USB Power Delivery.
- **PUF** is physically unclonable function.
- **CDR** is clock and data recovery.
- **HIL** is hardware-in-the-loop: the FPGA runs a real-time model of the power stage.

**How to decide:** A-plus is the current lead because it fits the time budget and still tells a power + security story for Blake and a layout story for Calvin. Pick B for the strongest combined story if the hours allow: power controls for Blake, data-converter layout for Calvin. Pick D for the most RTL and the least analog, though it gives Calvin the thinnest layout portfolio. Plain A is the fallback if even A-plus runs long.

## The basics, in plain words

This section is for readers without an electrical engineering background. Each project is a small custom chip. Two people split the work: Blake writes the digital logic, and Calvin draws the analog circuits by hand.

### What we're building and how

- **Tiny Tapeout:** a service that puts many small hobby designs onto one shared real chip. We get a small slice of it and get chips back about six months after we submit.
- **Tapeout:** the moment the finished design is sent to the factory. After that, nothing can change.
- **RTL:** code that describes digital circuits (like a program, but it becomes hardware). Blake writes this.
- **Layout:** the actual drawing of transistors and wires that the factory prints. Calvin draws the analog parts this way.
- **FPGA emulation:** running the digital design on a reprogrammable chip first, so we can test it for real before paying for silicon.
- **HIL (hardware-in-the-loop):** the FPGA pretends to be the power hardware, so the controller can be tested before any board exists.
- **DRC / LVS:** automatic checks that the layout follows the factory's rules and matches the circuit diagram.

### Building blocks that show up in the projects

- **ADC (analog-to-digital converter):** turns a real-world voltage into a number the chip can use. A thermometer reading turned into digits is the same idea.
- **Sigma-delta ADC:** a slow but very precise ADC. It takes many quick yes/no samples and averages them.
- **SAR ADC:** a faster ADC that finds the value like a guessing game ("higher or lower?").
- **PUF (physically unclonable function):** a chip fingerprint. Tiny manufacturing differences make every chip slightly different, and we read those differences out as a unique ID that can't be copied.
- **PWM (pulse-width modulation):** switching something fully on and off very fast. The share of time it's on sets how much power gets through, like a dimmer.
- **Feedback loop:** measure the output, compare it to the target, adjust, repeat. Cruise control in a car is a feedback loop.
- **Buck / boost / buck-boost converter:** circuits that turn one voltage into another. Buck steps down, boost steps up, buck-boost does either.
- **CV / CC:** constant voltage and constant current, the two modes of a lab power supply. It holds the voltage steady until the load pulls too much current, then holds the current steady instead.
- **USB-C PD:** the system that lets a USB-C charger agree on a voltage (5, 9, 15, or 20 V) with the device.
- **MAC (message authentication code):** a short tag attached to data that proves which device sent it and that nobody changed it.
- **Dead time:** a tiny pause between turning one switch off and the other on, so the two never short the supply together.

## Effort estimate (hours)

Blake can give at most 20 h/week, about 110 hours before Nov 25. With AI handling most of the RTL, tests, and CI, full Option B drops from 205 to about 118 Blake-hours (21.5 h/week), just over that budget. B-lean drops to about 91 hours (16.6 h/week), which fits with margin. All figures are rough planning estimates (plus or minus 30-50%), and they include learning time. The AI figures are net of the time spent reviewing AI output.

| Option | Blake, no AI (h) | Blake, with AI (h) | Blake h/week, with AI | Fits 20 h/week? | Blake must-tier, with AI (h) | Calvin, no AI (h) | Calvin, with AI (h) | Calvin h/week, with AI |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| **A-plus. Secure power monitor (recommended)** | 157 | 90 | 16.4 | Yes | 66 | 173 | 135 | 24.5 |
| B. USB-C PD bench PSU | 205 | 118 | 21.5 | Just over | 58 | 183 | 134 | 24.4 |
| B-lean (see levers) | 154 | 91 | 16.6 | Yes | 58 | 161 | 111 | 20.1 |
| D. 8-phase buck | 206 | 122 | 22.2 | Just over | 89 | 116 | 86 | 15.6 |
| A. Sigma-delta + PUF | 109 | 66 | 11.9 | Yes, with room | 60 | 168 | 131 | 23.9 |
| C. SerDes | 144 | 87 | 15.9 | Yes | 65 | 213 | 167 | 30.4 |

Work that can wait until after Nov 30 is excluded from the "before tapeout" figures: FPGA HIL, RP2040 firmware, SCPI, and board design add another 30-60 hours each. Only the RTL that goes into silicon has to be done by tapeout. The emulation and demo work can run from December through June while the chips are in fab.

### Levers if Blake's time runs short

| Lever | Saves Blake (h) | Cost |
| --- | --- | --- |
| Move the reference model (MATLAB or Python) to Calvin | 15 | Calvin +15 h; he needs to know the controller math |
| Move SAR logic RTL to Calvin (it sits next to his DAC timing anyway) | 6 | Calvin +6 h |
| Keep the efficiency optimizer's knobs in RTL (dead time, fsw, telemetry registers) but run the search loop in RP2040 firmware after tapeout | 20 | Optimizer is no longer "in silicon"; same demo result |
| Drop light-load modes (PFM, diode emulation) | 10 | Worse light-load efficiency |
| Ship open-loop + CV only, CC as stretch | \~15 | Weaker bench-PSU demo |
| Calvin writes block-level testbenches from Blake's specs | 10-20 | Calvin needs SV or cocotb ramp-up |

B-lean in the table above applies the first four levers on Blake's side. On Calvin's side it uses tt06-sar with fewer changes and drops the delay line (coarse dead time only).

USB-C PD handshakes are **not** in the RTL for any option. A standalone PD sink IC handles the protocol on the board, so it adds no RTL or learning load on Blake before tapeout. Only the optional PD source mode (pinned for later) would need protocol work, and that would be RP2040 firmware.

### AI acceleration assumptions

Blake acts as the AI manager. He writes specs and makes the decisions; AI writes most of the code, tests, and docs; Blake reviews every change. The factors below are the share of raw hours left after AI help.

| Task type | Hours left with AI | What AI does | What stays human |
| --- | --- | --- | --- |
| Well-specified RTL + unit tests (SPI, regs, DPWM, protection, ADC SPI) | \~45% | Writes RTL and tests from the module spec | Spec, review, corner cases |
| Control and algorithm RTL (CV/CC loops, AVP, efficiency optimizer, CDR) | \~60% | Drafts fixed-point RTL and sweeps | Stability and margin sign-off |
| Gate-level sim + regression | \~60% | Triage logs, bisect failures | Timing and X-propagation debug |
| Docs, info.md | \~30% | Writes | Accuracy check |
| Reference model, firmware | 40-50% | Writes the code | Checks against the math |
| Spec, interface contract | \~70% | Drafts tables | Every decision |
| Learning | \~70% | Tutoring, worked examples | Understanding it |
| Calvin analog design + layout | 85-90% | ngspice sweep scripts, Magic TCL, DRC fix hints | Nearly all of it |
| Calvin flow, hardening, integration | \~65% | LibreLane/TCL scripting, log triage | Signoff |
| AI workflow setup (CI/CD, prompt and spec templates) | +8 h added once |  | Setting it up |

Workflow that makes this safe:

1. **Spec first.** Each module gets a one-page spec (ports, timing, register fields, reset state) before any code.
2. **Independent verification.** One AI session writes the RTL from the spec. A separate session writes the testbench and assertions from the same spec without seeing the RTL. That way a shared misunderstanding can't pass its own tests.
3. **Golden vectors.** The reference model (MATLAB or Python) generates expected outputs for the control blocks.
4. **CI/CD on every push.** GitHub Actions runs lint (Verilator), the unit sims, the TT hardening flow, and precheck. Tiny Tapeout template repos ship GitHub Actions workflows for this; confirm what the analog template includes. CI needs open-source simulators (Icarus, Verilator, or cocotb), so Vivado xsim stays a local tool.
5. **Human gates.** Architecture, the interface contract, loop stability, gate-level debug, and anything that drives the gates (dead time, protection) get a line-by-line human review.

**Where this lands:** with Blake capped at 20 h/week, B-lean fits with about 19 hours of margin. Full B is roughly 8 hours over, so trim one target item (light-load modes or the soft-start/telemetry width) or let the plan's 30-50% uncertainty decide in week 2. The other input still needed is how many hours a week Calvin can commit; with AI help he needs about 20-24 h/week for B or B-lean.

## Analog design risk: how much does each option need?

A-plus needs one real analog circuit, the sigma-delta integrator, plus a comparator and a ring-oscillator cell that are much easier. Every option except C still produces a working chip if all the custom analog is dropped. That's the key protection, since analog design is our weakest skill. Custom analog work is about 90-110 of Calvin's hours for A-plus, A, and B, and is roughly half that for D.

### Analog difficulty ladder

Not all "analog" is equally hard. The levels below run from easiest to hardest.

| Level | What it means in plain words | Examples in these options |
| --- | --- | --- |
| 0. None | Only digital logic; the tools place it automatically | All RTL blocks |
| 1. Digital-style custom cell | Hand-drawn layout built from inverters. No bias currents or amplifiers. The work is making the layout neat and symmetric | PUF ring oscillator cell, delay line |
| 2. Reuse a proven open design | Copy a block that already worked on silicon and change little | tt06-sar used as-is |
| 3. Clocked comparator | A small, well-documented circuit (the "StrongARM" latch) that decides which of two voltages is higher on each clock. It has many published examples and needs no bias currents | Sigma-delta comparator, window comparator |
| 4. New analog with biasing | Needs an amplifier, bias currents, stability, and settling checks. Small layout mistakes change how it behaves | Sigma-delta integrator (if built with an op-amp), SAR adapted to a new input |
| 5. High-speed analog | Drivers, samplers, and multi-phase clocks at speeds where every wire matters | All three SerDes analog blocks |

### Per option

| Option | Custom analog blocks (level) | Hardest block | Calvin analog hours, no AI / with AI | Working chip with zero custom analog? | Analog risk |
| --- | --- | --- | --- | --- | --- |
| **A-plus (recommended)** | PUF cell (1), comparator (3), integrator (4), current-input switch (1-2) | Integrator | \~109 / \~92 | Yes: external-RC mode keeps the ADC, power math, limiter, and PUF signing working | Medium; lowest real analog of the strong options |
| A | PUF cell (1), comparator (3), integrator (4) | Integrator | \~105 / \~89 | Yes: external-RC mode | Medium |
| B | SAR (2 if reused as-is, 4 if adapted), delay line (1) | SAR adaptation | \~120 / \~92 | Yes: external SPI ADC and coarse dead time | Medium-high |
| D | Window comparator (3), droop comparator (3) | Comparators | \~53 / \~45 | Yes: external comparator on a digital pin | Low |
| C | TX driver, RX sampler, phase generator (all 5) | All three | \~145 / \~122 | No: the chip would be a plain digital link | High |

Hours are the analog-only slice of Calvin's estimates: learning, schematic, layout, and post-layout sims. Integration and precheck are not included.

### What can go wrong on silicon (and why the fallbacks matter)

- **Comparator offset:** the comparator thinks two voltages are equal when they're a few millivolts apart. In a sigma-delta, this shows up as a fixed reading error that calibration can remove.
- **Integrator instability or slow settling:** the integrator's amplifier oscillates or can't keep up. This is the most likely analog failure in A and A-plus.
- **Layout parasitics:** wires add unexpected capacitance and resistance, so post-layout behaviour differs from the schematic. PEX sims catch most of this.
- **The analog pin path:** the route from the chip pin to our circuit adds resistance and capacitance, which affects anything that samples fast ([TT analog specs](https://www.tinytapeout.com/specs/analog)).
- **Mismatch:** two "identical" transistors aren't. That's good for the PUF (it's the fingerprint) and bad for the comparator. Budget Monte Carlo sims (randomized mismatch runs) for the comparator.

### How we keep analog off the critical path

1. **Digital first.** The RTL macro is hardened and placed so it works on its own. Analog blocks connect through a mode switch, and the default mode uses the external or fallback path.
2. **Cut dates per block.** If a block isn't on schedule, it drops to its fallback and the chip still tapes out:
   - Comparator: schematic sims pass by Oct 31.
   - Integrator: schematic sims pass by Nov 7, layout clean by Nov 14.
   - PUF cell: layout clean by Oct 31.
3. **Simplest version first.** For A-plus, try a passive RC integrator built from on-chip resistors and capacitors before an op-amp integrator. It's lower performance, but it's a level 2-3 job instead of level 4.
4. **Start from proven designs.** Use published StrongARM comparators and silicon-proven Tiny Tapeout analog projects (check each license) instead of blank-page design.
5. **Budget learning and checks.** Calvin's estimate includes learning time, corner sims (hot, cold, fast and slow process), PEX, and Monte Carlo for the comparator. These are the checks that get skipped under time pressure.
6. **Get an outside review.** Ask the Tiny Tapeout Discord analog community for a schematic and layout review before Nov 14.

**Bottom line:** with A-plus, the worst analog outcome is a chip that measures through the external-RC path instead of the on-chip integrator. Everything Blake built still works, and Calvin still has a silicon-measured comparator and custom PUF cell. One input is still missing: how much analog design Calvin has done before, which decides whether the integrator stays a target or becomes a stretch goal.

## Career pitch

Every option tells two parallel stories, one for each of you, and the option decides who each story impresses. Blake's: design and emulate the full system on FPGA, take it to silicon, and validate it on hardware. That shows range beyond FPGA while keeping FPGA as the core. Calvin's: design and lay out custom analog cells, integrate them with a digital macro, sign off the full chip, and measure the cells on silicon. That's the portfolio analog layout and mixed-signal teams hire for.

### Blake's elevator pitch per option

| Option | 30-second pitch | Who it lands with |
| --- | --- | --- |
| B | "I designed a digital power controller ASIC for a USB-C powered bench supply: CV/CC regulation, buck-boost mode control, and an RTL loop that tunes its own dead time and switching frequency for efficiency. I emulated it on FPGA against a real-time plant model before tapeout." | Power-supply, digital-power, USB-C/IoT, and automotive teams; firmware architects |
| D | "I built an 8-phase interleaved buck controller like a GPU VRM, with phase shedding and current balancing, verified it in FPGA HIL, and taped it out." | GPU/CPU power, data center power, VRM vendors |
| A | "I taped out a mixed-signal chip with a sigma-delta ADC and a ring-oscillator PUF, and compared custom-layout cells against standard cells on silicon." | ASIC/mixed-signal, hardware security |
| C | "I built a serial link with 8b/10b coding, PRBS checking, and digital clock recovery, then proved it with on-chip loopback." | High-speed IO, networking, FPGA transceiver teams |

### Calvin's elevator pitch per option

| Option | 30-second pitch | Who it lands with |
| --- | --- | --- |
| B | "I adapted and laid out an 8-bit SAR ADC and a 16-tap delay line in SKY130, verified them with post-layout PEX sims, integrated them with a digital power controller, and measured the ADC on silicon against an external reference ADC." | Data-converter, mixed-signal, and analog layout teams; PMIC (power management IC) layout |
| D | "I designed the fast comparators and owned full-chip integration and signoff (DRC, LVS, precheck) for a multiphase controller ASIC." | Physical design and integration roles, PMIC teams |
| A | "I laid out a custom symmetric ring-oscillator PUF cell, a sigma-delta integrator, and a comparator, then compared custom vs standard-cell matching on silicon." | Analog layout, matching-sensitive design, security IC teams |
| C | "I designed a differential driver, a sampler, and a multi-phase clock generator for a serial link, verified with on-chip loopback." | High-speed IO and SerDes layout teams |

### Blake's resume bullets (Option B, draft)

- Architected and implemented a digital buck-boost power controller ASIC (SKY130, Tiny Tapeout) with CV/CC and input-power limiting, SPI register interface, and fault protection.
- Designed an RTL efficiency optimizer (extremum-seeking on dead time and switching frequency) and live efficiency telemetry.
- Verified the controller in FPGA hardware-in-the-loop against a fixed-point power-stage model, then correlated the model to a physical 45 W USB-C PD power stage.
- Partnered with an analog designer to integrate an open-source SAR ADC and a custom delay line, with an external-ADC fallback and a live compare mode for silicon characterization.

### Calvin's resume bullets (Option B, draft)

- Adapted an open-source SKY130 SAR ADC (cap DAC, comparator, input mux) into a 2-channel single-ended front end, then completed layout, DRC/LVS, and PEX-based post-layout verification.
- Designed and laid out a 16-tap delay line (\~1.25 ns per tap target) for fine dead-time control, verified across PVT corners.
- Owned top-level mixed-signal integration of a digital macro with custom analog blocks on a Tiny Tapeout 2x2 analog tile, through precheck and tapeout.
- Characterized the on-chip SAR on silicon with a built-in compare mode against an external 12-bit reference ADC (offset, gain, DNL/INL).

### Interview story structure

1. **Problem:** USB-C PD inputs range from 5 to 20 V, so a single regulator must both buck and boost.
2. **Architecture choices:** min-select multi-loop control, shadow registers, and a fallback ADC path.
3. **Risk management:** FPGA HIL before any board, tiered goals, and a compare mode to de-risk the analog.
4. **Results:** efficiency curve with the optimizer off vs on, CV/CC crossover captures, and model-vs-hardware correlation.
5. **Team:** how the work split with Calvin, and the interface contract between the digital and analog sides.

Calvin tells the same arc from the layout side:

- **Problem:** the controller needs its own sense ADC in a tiny area.
- **Choices:** single-ended inputs with a mux to save pins, and delay-cell sizing.
- **Risk:** start from the silicon-proven tt06-sar, with an external-ADC fallback.
- **Results:** post-layout vs silicon SAR numbers, and delay-line tap spread across corners.
- **Team:** the interface contract.

## Shared foundation (all options)

About 30% of the work is the same whichever option you pick: the SPI register interface, RP2040 firmware, the verification setup, and the TT integration flow. Start it on Oct 21, before the final pick is fully settled.

### Tiny Tapeout constraints

| Item | Value | Source |
| --- | --- | --- |
| Shuttle | TTSKY26d (SKY130A), closes 2026-11-30 | [TT runs](https://tinytapeout.com/runs) |
| Silicon | Chips expected 2027-05-12, est. shipping 2027-06-09 | [TT runs](https://tinytapeout.com/runs) |
| Area | 2x2 analog = \~334 x 225 um (\~4-5 digital-tile equivalents) | [TT analog specs](https://www.tinytapeout.com/specs/analog) |
| Size limit | Analog projects are 1x2 or 2x2 only | [TT FAQ](https://www.tinytapeout.com/faq/) |
| IO | 8 in, 8 out, 8 bidirectional, clk, rst\_n, ua\[0..5\] analog | [TT analog specs](https://www.tinytapeout.com/specs/analog) |
| Clock | \~50 MHz max on the digital IO | [TT FAQ](https://www.tinytapeout.com/faq/) |
| Supply | 1.8 V VDPWR; 3.3 V VAPWR only with the \_3v3 template | [TT analog specs](https://www.tinytapeout.com/specs/analog) |
| Analog pins | EUR 40 each for the first 2, EUR 100 each after that | [TT analog specs](https://www.tinytapeout.com/specs/analog) |
| Budget | \~EUR 975 (2x2 tiles, 2 analog pins, 2 dev kits, shipping) | plan.md |

### Roles

| Area | Blake | Calvin |
| --- | --- | --- |
| Spec | Architecture, register map, pinout, interface contract | Analog block specs (range, speed, area) |
| Design | All RTL, RP2040 firmware, host scripts (AI-generated from Blake's specs; Blake reviews and signs off) | xschem schematics, Magic layout, custom cells |
| Verification | SV testbenches, gate-level sim, FPGA emulation/HIL | ngspice, PEX (parasitic extraction) post-layout sims, mixed-signal checks |
| Physical | Area and timing feedback from the digital hardening | Hardening the digital macro, top-level integration, DRC/LVS (design rule check / layout vs schematic), precheck |
| Hardware | Board requirements, bring-up scripts | Board review for analog sense paths |

### Interface contract (week 1 deliverable)

- One doc that both of you sign off on. It lists every pin, power domain, analog macro port, timing assumption (SAR start/done, sample strobe), and reset state.
- Changing it after week 2 needs both of you to agree. Most mixed-signal tapeout failures are interface mismatches, not bad blocks.

### Method: FPGA first

1. Write the RTL with every analog macro behind a wrapper. A generic or parameter selects silicon or an FPGA stand-in.
2. Run the SV testbench and the reference model (MATLAB/Simulink or Python, decision pending) and generate golden vectors.
3. Emulate on FPGA with the same RP2040 firmware and host scripts you'll use with silicon.
4. For power options, run HIL: a real-time power-stage model on the FPGA closes the loop with no board.
5. Harden, run gate-level sim, then submit.
6. After tapeout, correlate HIL against the real board, then against silicon.

### Common modules (reused by every option)

| Module | What it does | How it connects | Est. cells | Notes |
| --- | --- | --- | --- | --- |
| spi\_slave | Receives commands from the RP2040 helper chip over a simple 4-wire link | 4 pins to the RP2040 | 100-150 | Runs on the chip's one main clock, which avoids timing bugs |
| reg\_file | The chip's settings and status panel: numbered slots the RP2040 can read and write. Includes safety features like locking risky settings while running | Internal | 300-500 | Keep each setting only as wide as needed, to save space |
| frame\_ctrl | Packs each command into a fixed format (read or write, which slot, the value), with an optional error check | Between spi\_slave and reg\_file | 80-150 | Error check is a target-tier extra |
| id\_scratch | A fixed ID value and a test slot, to prove the link works on day one | reg\_file | <20 | The first thing we test on real chips |
| dbg\_mux | Lets us route internal signals out to spare pins so we can see them on a scope | reg\_file | 30-60 | Essential when debugging real silicon |
| rp2040 fw | Software on the RP2040 that talks to the chip, takes simple text commands from a PC over USB, and streams back readings | USB to PC | n/a | Same software for the FPGA test setup and the real chip |

### Shared week-1 gates (by Oct 25)

- [ ] Option locked and interface contract signed
- [ ] Toolchain proven: a dummy 2x2 analog-template design passes TT precheck end to end
- [ ] HDL decision made (Verilog default; VHDL only if the GHDL smoke test passes)
- [ ] spi\_slave and reg\_file RTL with a passing SV testbench
- [ ] Reference model tool chosen (MATLAB vs Python)

## Option B (main): USB-C PD bench supply controller

Option B is a digital controller chip for a 4-switch non-inverting buck-boost. It runs from any USB-C PD charger (5-20 V) and delivers 0-15 V at up to 3 A, with CV/CC, input-power limiting, and an RTL efficiency optimizer. The on-chip SAR closes the fast loop, and an external 12-bit ADC provides accurate telemetry and a fallback.

**In plain words:** the brain of a small lab power supply that plugs into any USB-C charger. You dial in a voltage and a current limit, and the chip keeps the output steady while it constantly tunes itself to waste as little energy as possible.

&#91;embedded content: Option B block sketch: chip, analog macros, power board\]

All RTL is FPGA-emulated first. The SAR and delay line are the only custom analog; the external ADC path is the fallback for both.

### Target specs

| Parameter | Target | Notes |
| --- | --- | --- |
| Input | 5-20 V USB-C PD; benchtop supply for bring-up | 60 W (20 V / 3 A) charger covers full output |
| Output | 0-15 V, 0-3 A (45 W max) | \~90% efficiency assumed |
| Control | CV + CC + input power limit, min-select | Bumpless crossover |
| Switching | 100-500 kHz, programmable | 250 kHz = 200 counts at 50 MHz (\~7.6 bits coarse) |
| Dead time | 1.25 ns steps with delay line, 20 ns without | Delay line required for adaptive dead time |
| On-chip ADC | 8-bit SAR (tt06-sar class), 2 channels: Vout, Iout | 58.6 mV and 11.7 mA per step |
| External ADC | 12-bit, 4+ channels, SPI: Vin, Iin, Vout, Iout | 3.7 mV and 0.7 mA per step |
| Host | RP2040 over SPI; SCPI-like USB commands | e.g. VOLT 5.0, CURR 0.5, MEAS:VOLT? |

### Module specs

| Module | Owner | What it does | Key settings | Est. cells | Difficulty |
| --- | --- | --- | --- | --- | --- |
| Common blocks | Blake | Talks to the RP2040 and stores settings (see shared foundation) | See shared foundation | 500-850 | Low |
| dpwm\_core | Blake | Makes the fast on/off switching signals, and tells the ADC the quiet moment to take a reading | PERIOD, DUTY\_x, ADC\_CFG | 150-250 | Low-medium |
| deadtime\_gen | Blake | Adds a tiny safety pause so the two switches in each pair are never on together (which would short the supply) | DEADTIME, delay-line taps | 80-150 | Medium |
| mode\_fsm | Blake | Decides whether to step the voltage down, up, or both, based on input vs output, without flip-flopping at the border | MODE\_HYST, Vin, Vout | 60-120 | Medium |
| ctrl\_loops | Blake | The feedback loops that hold the set voltage, cap the current, and stay within what the charger can supply; the lowest request wins | VSET, ISET, PLIM, KP/KI | 600-1000 | High (getting the math stable) |
| softstart | Blake | Ramps the output up slowly at power-on instead of jumping | SS\_RATE | 40-80 | Low |
| protect | Blake | Watches for too much current or voltage, shuts the switches off, and stays off until cleared | STATUS, OVP\_UVP, ocp\_n | 80-150 | Medium (must work first time) |
| lightload | Blake | Saves energy when the load is small by switching less often | ext\_cmp, CTRL | 80-150 | Medium |
| eff\_opt | Blake | Slowly nudges switching settings, keeps whatever wastes less power, and repeats | EFF\_CFG, telemetry | 200-350 | High (noisy measurements) |
| telemetry | Blake | Calculates power in, power out, efficiency, and energy used, for display on a PC | ADC data | 150-300 | Medium |
| adc\_sel\_cmp | Blake | Picks which ADC the loop trusts, compares the on-chip ADC with the board's ADC, and falls back if they disagree | ADC\_SAR, ADC\_EXT, DIFF\_LIMIT | 60-120 | Low |
| ext\_adc\_spi | Blake | Reads the accurate ADC chip on the board at the right moment in each cycle | Pins | 80-150 | Low |
| sar\_logic | Blake + Calvin | Runs the on-chip ADC's "higher or lower?" guessing game and picks which input to measure | start, done, bits | 50-100 | Medium |
| sar\_analog | Calvin | The analog half of the on-chip ADC: capacitors and a comparator, adapted from a proven open-source design | ua\[0\], ua\[1\] | Custom | High |
| delay\_line | Calvin | A chain of tiny delays that lets the safety pause be set in very fine steps (about a nanosecond) | Taps to deadtime\_gen | Custom | Medium |
| puf (optional) | Blake | Chip fingerprint from 32 tiny oscillators | PUF regs | 400-600 | Low; first to cut |

Area check: the digital parts total roughly 2,500-4,300 cells against about 4,500 available in a 2x2, before the SAR and delay line take their share. That's tight, so run synthesis in week 2 and cut the PUF first if needed.

### Pin map (summary)

| Pins | Use |
| --- | --- |
| ui\[0:2\], uo\[0\] | SPI to RP2040 (sclk, cs\_n, mosi / miso) |
| uo\[1:4\] | Gate signals Q1-Q4 |
| uo\[5:6\], ui\[3\], uio\[0\] | External ADC SPI |
| ui\[4\] | ocp\_n from the board's fast comparator |
| ui\[5\] | Zero-cross comparator (diode emulation) |
| ui\[6\] | hw\_kill\_n |
| uo\[7\] | fault\_n / irq |
| uio\[2:7\] | Debug mux |
| ua\[0\], ua\[1\] | Vout sense, Iout sense to SAR |

Safety: when your project isn't selected on the shared chip, other projects can drive these pins. Gate drivers default to off, and the RP2040 controls a separate hardware enable.

### Week-by-week plan

| Week | Dates | Blake | Calvin | Checkpoint (end of week) |
| --- | --- | --- | --- | --- |
| 1 | Oct 19-25 | Write the spec, settings list, and pin list; agree the interface with Calvin; set up automated testing and AI templates; build the RP2040 link and settings panel with tests; start the math model | Install tools; push a dummy design through Tiny Tapeout's checks; study and simulate the open-source ADC; sketch the delay cell | Interface agreed; dummy design passes; ADC simulation matches its published results |
| 2 | Oct 26-Nov 1 | Build switching signals, safety pause, step-up/down logic, and protection, each with tests; first size check; FPGA model of the power hardware | Adapt the ADC to two inputs; draw and check the delay chain | Design fits (or cut the fingerprint); ADC sims OK; Blake's hours on track for full B, or stay lean |
| 3 | Nov 2-8 | Build the voltage/current/power feedback loops, soft-start, and board-ADC reader; close the loop on the FPGA with the RP2040 | Draw the ADC; check the delay chain with real wiring effects | Voltage and current hold steady in the FPGA model; delay chain clean, or fall back to coarse |
| 4 | Nov 9-15 | Build the efficiency tuner, light-load mode, and telemetry; full test run; turn the digital design into a layout with Calvin | Check the ADC layout; put all the pieces together on the chip | Whole chip passes its checks; efficiency tuner works in the FPGA model |
| 5 | Nov 16-22 | Final simulations of the real gate-level design; write the docs and test plan; board requirements | Whole-chip simulations with real wiring; fixes | Feature freeze Nov 21 |
| 6 | Nov 23-29 | Fix anything Tiny Tapeout's checks flag; submit by Nov 25 | Same | Submitted; spare days until Nov 30 |

What you get at each stage:

- **End of week 1:** the link to the chip proven in sim, plus a frozen interface.
- **End of week 3:** a working closed-loop controller on the FPGA. This is a demo-able result even if tapeout slips.
- **End of week 4:** a full-chip layout.
- **End of week 6:** submitted silicon.

### Tiers

- **Must ship:** common blocks, dpwm\_core, deadtime\_gen (coarse), protect, mode\_fsm, ext\_adc\_spi, open-loop duty control.
- **Target:** closed-loop CV + CC + Pin limit on the external ADC, softstart, telemetry, eff\_opt, std-cell PUF.
- **Stretch:** on-chip SAR in the loop, delay-line fine dead time, compare mode on silicon, constant-power mode.

### Risks and difficulty

| What could go wrong | Who | Likelihood | Impact | Backup plan |
| --- | --- | --- | --- | --- |
| Adapting the on-chip ADC takes longer than planned (neither of us is an analog specialist) | Calvin | High | Medium | Use the open-source design nearly as-is; the board's ADC keeps everything working anyway |
| The design doesn't fit in the chip area | Blake | Medium | High | Check size in week 2; share one multiplier; cut the fingerprint block first |
| The feedback loops oscillate or overshoot | Blake | Medium | Medium | Loop settings live in registers so they can be retuned on the real chip; test them in the model and on the FPGA first |
| The fine-delay chain varies chip to chip or with temperature | Calvin + Blake | Medium | Low | Calibrate it in software; the coarse version always works |
| A bug turns both switches on at once and shorts the supply | Blake | Low | High | Automated checks in testing; switches default off; separate hardware enable; current-limited bench supply at first power-on |
| The chip and the analog parts don't connect as expected | Both | Medium | High | A signed interface agreement; a full-chip simulation in week 5 |
| Other designs on the shared chip toggle our pins | Board | Medium | Medium | Board holds the switches off by default; RP2040 must enable them |
| Picking MATLAB vs Python drags on | Blake | Low | Low | Decide by Oct 25; either works |

What's hard for each of you:

- **Blake:** fixed-point multi-loop control and the efficiency optimizer are new territory. The rest maps directly onto FPGA experience.
- **Calvin:** the SAR is the long pole: matching, comparator offset, layout parasitics. The delay line is easier but still timing-sensitive. Integration and precheck also land on Calvin in weeks 4-6, so protect that time.

### Effort breakdown (hours)

| Task | Owner | No AI (h) | With AI (h) | AI role | When | Tier |
| --- | --- | --- | --- | --- | --- | --- |
| AI workflow setup (CI/CD, templates) | Blake | 0 | 8 | Human sets it up | Before tapeout | Must |
| Spec, reg map, contract | Blake | 10 | 7 | Draft, human decides | Before tapeout | Must |
| Common blocks RTL + TB | Blake | 20 | 9 | AI writes RTL + tests | Before tapeout | Must |
| DPWM, dead time, mode FSM | Blake | 18 | 8 | AI writes RTL + tests | Before tapeout | Must |
| Protection + fault latch | Blake | 8 | 4 | AI writes RTL + tests | Before tapeout | Must |
| Ext ADC SPI, ADC select/compare | Blake | 12 | 5 | AI writes RTL + tests | Before tapeout | Must |
| Gate-level sim + regression | Blake | 15 | 9 | AI triage, human debug | Before tapeout | Must |
| Docs/info.md | Blake | 6 | 2 | AI writes | Before tapeout | Must |
| Learn: TT/LibreLane flow | Blake | 8 | 6 | AI tutoring | Before tapeout | Must |
| CV/CC/Pin loops (fixed point) | Blake | 30 | 18 | AI drafts, human checks stability | Before tapeout | Target |
| Efficiency optimizer | Blake | 20 | 12 | AI drafts, human checks stability | Before tapeout | Target |
| Learn: digital power control, fixed point | Blake | 15 | 10 | AI tutoring | Before tapeout | Target |
| Reference model (MATLAB/Python) | Blake | 15 | 8 | AI codes model | Before tapeout | Target |
| Soft-start, telemetry | Blake | 12 | 5 | AI writes RTL + tests | Before tapeout | Target |
| Light-load (PFM, diode emulation) | Blake | 10 | 4 | AI writes RTL + tests | Before tapeout | Stretch |
| SAR logic RTL | Blake | 6 | 3 | AI writes RTL + tests | Before tapeout | Stretch |
| FPGA HIL plant + bring-up | Blake | 25 | 15 | AI codes, bench time human | After tapeout | Target |
| RP2040 firmware + SCPI | Blake | 15 | 6 | AI writes | After tapeout | Must |
| Board requirements + bring-up scripts | Blake | 10 | 8 | Mostly human | After tapeout | Must |
| Toolchain + template precheck | Calvin | 10 | 6 | TCL/flow scripting | Before tapeout | Must |
| Digital macro hardening | Calvin | 15 | 10 | TCL/flow scripting | Before tapeout | Must |
| Top integration + full DRC/LVS | Calvin | 20 | 13 | TCL/flow scripting | Before tapeout | Must |
| Mixed-signal top sim | Calvin | 10 | 8 | Scripted sweeps | Before tapeout | Must |
| Precheck + submit | Calvin | 8 | 5 | TCL/flow scripting | Before tapeout | Must |
| SAR layout + DRC/LVS | Calvin | 35 | 30 | Magic TCL scripts | Before tapeout | Stretch |
| SAR adapt: schematic + sims | Calvin | 30 | 22 | Scripted sweeps | Before tapeout | Stretch |
| Learn: SAR (study tt06-sar, cicsim) | Calvin | 20 | 14 | AI tutoring | Before tapeout | Stretch |
| Delay line schematic/layout/PEX | Calvin | 20 | 15 | Scripted sweeps | Before tapeout | Stretch |
| SAR PEX + post-layout sims | Calvin | 15 | 11 | Scripted sweeps | Before tapeout | Stretch |
| Board design (power stage, PD sink) | Calvin | 30 | 24 | BOM/review help | After tapeout | Must |

## Option D (possible): 8-phase interleaved buck controller

Option D is a GPU/CPU-VRM-style controller (VRM is voltage regulator module). It drives up to 8 buck phases, 45 degrees apart, from 12 V down to about 1 V, with current balancing, phase shedding, and load-line control. It carries the most RTL and the least custom analog of all the options. The cost is a more complex external board.

**In plain words:** the kind of power controller that feeds a graphics card. Instead of one big converter, it runs up to 8 small ones taking turns, which spreads the heat and gives a smoother output. The chip decides how many to run and keeps them sharing the load evenly.

&#91;embedded content: Option D block sketch: multiphase controller and board\]

Only the window comparator is custom analog. The phase count is a parameter, so the same RTL drives 3 real phases or 8 emulated ones.

### Target specs

| Parameter | Target | Notes |
| --- | --- | --- |
| Topology | Synchronous buck, N = 1-8 phases (parameter) | One PWM per phase into smart power stages (DrMOS style) |
| Input / output | 12 V in, 0.6-1.8 V out (demo scaled down as needed) | Test 3 phases on hardware, 8 in HIL |
| Switching | 250 kHz per phase; 2 MHz effective ripple with 8 phases | 200 counts/period, 25 counts between phases at 50 MHz |
| Sensing | Per-phase current via an external 8-ch SPI ADC; Vout via on-chip SAR or window comparator |  |
| Host | SPI regs + VID-style output voltage register; PMBus optional |  |

### Module specs

| Module | Owner | What it does | Est. cells | Difficulty |
| --- | --- | --- | --- | --- |
| Common blocks | Blake | Talks to the RP2040 and stores settings | 500-850 | Low |
| phase\_dpwm | Blake | Makes up to 8 switching signals that take turns evenly, like cylinders firing in an engine | 300-500 | Medium |
| phase\_mgr | Blake | Turns phases off when the load is light and back on when it's heavy, without a hiccup | 150-250 | High |
| i\_balance | Blake | Keeps every phase carrying the same share of current so none overheats | 200-350 | Medium |
| vloop\_avp | Blake | Main feedback loop holding the output voltage, letting it dip slightly under heavy load on purpose (as real GPU supplies do) | 400-700 | High |
| transient | Blake | When the load jumps suddenly, turns every phase on at once to catch it | 50-100 | Medium |
| vid\_ramp | Blake | Sets the output voltage and moves it smoothly to a new value when asked | 60-100 | Low |
| protect | Blake | Shuts down on too much current or wrong voltage | 120-200 | Medium |
| ext\_adc\_spi | Blake | Reads each phase's current from an ADC chip on the board | 80-150 | Low |
| vout\_sense | Calvin | Analog circuit that tells the chip if the output is too high, too low, or OK | Custom | Low-medium |
| droop\_cmp | Calvin | Fast analog alarm that spots a sudden voltage dip | Custom | Medium |

### Week-by-week plan

| Week | Dates | Blake | Calvin | Checkpoint |
| --- | --- | --- | --- | --- |
| 1 | Oct 19-25 | Spec, settings, interface; RP2040 link; math model of the multi-phase power stage | Install tools, dummy design through checks; sketch the voltage-window comparator | Interface agreed; dummy design passes |
| 2 | Oct 26-Nov 1 | Phase switching signals, voltage setting, protection; size check; FPGA model of 3 phases | Draw and check the comparator | 8 phases fit, or set a lower max |
| 3 | Nov 2-8 | Voltage loop and current sharing; 3 phases working on the FPGA | Reuse the ADC or keep the comparator; simulate with real wiring | 3 phases hold voltage and share current in the FPGA model |
| 4 | Nov 9-15 | Phase on/off manager, fast-jump response; all 8 phases on the FPGA; turn into layout | Put the chip together; whole-chip checks | Chip passes checks; phases switch on/off cleanly |
| 5 | Nov 16-22 | Gate-level simulations, docs, test plan | Whole-chip simulations | Freeze Nov 21 |
| 6 | Nov 23-29 | Fix check failures, submit | Same | Submitted |

### Tiers

- **Must:** phase\_dpwm with fixed N, voltage loop, protection.
- **Target:** current balancing, AVP, phase shedding.
- **Stretch:** transient boost, PMBus, on-chip SAR.

### Risks and difficulty

| What could go wrong | Who | Likelihood | Impact | Backup plan |
| --- | --- | --- | --- | --- |
| 8 phases plus current sharing don't fit in the chip area | Blake | Medium | High | Reuse one math block for all phases; cap at 4-6 phases |
| A board with 8 power stages is complex and costly | Both | High | Medium | Test 2-3 phases on a ready-made TI board; show all 8 only in the FPGA model |
| Measuring 8 currents needs 8 ADC channels | Board | Medium | Medium | Use an 8-channel ADC chip on the board, timed to each phase |
| Turning phases on or off causes current spikes | Blake | Medium | Medium | Only change at the start of a cycle; automated checks in testing |

What's hard for each of you:

- **Blake:** nearly all the risk is digital control (phase management, AVP), which plays to your strengths but is a heavy load in 5 weeks.
- **Calvin:** light analog. That frees time for integration and could let him take on more of the board.

## Option A (baseline): Sigma-delta ADC + PUF

Option A is the lowest-risk chip. It combines a first-order sigma-delta ADC (on-chip integrator and comparator, plus an RTL CIC decimator) with a ring-oscillator PUF built two ways: standard cells and Calvin's custom symmetric cell. It's a solid mixed-signal and security story, but the weakest fit for a power-supply career.

**In plain words:** two separate experiments on one chip. One is a precise voltage meter. The other is a chip fingerprint, built two ways so we can compare a hand-drawn version against a standard one.

&#91;embedded content: Option A block sketch: sigma-delta and PUF\]

The external-RC mode swaps Calvin's integrator for board parts, so the CIC decimator ships even if the integrator doesn't.

### Module specs

| Module | Owner | What it does | Est. cells | Difficulty |
| --- | --- | --- | --- | --- |
| Common blocks | Blake | Talks to the RP2040 helper chip and stores settings (see shared foundation) | 500-850 | Low |
| cic\_decim | Blake | Turns the ADC's stream of fast yes/no bits into a clean number, trading speed for precision (you pick how much) | 300-500 | Medium |
| sd\_mode\_mux | Blake | Switch that picks the on-chip ADC front end or a backup built from board parts | 20-40 | Low |
| puf\_ctrl | Blake | Runs the fingerprint: picks oscillator pairs, counts how fast each runs, and turns the differences into ID bits | 200-300 | Low-medium |
| puf\_array\_a | Blake | 32 tiny oscillators built from standard library parts; their speed differences are the fingerprint | 400-600 | Low |
| puf\_array\_b | Calvin | The same idea, but hand-drawn and carefully balanced, to compare against array A | Custom | Medium |
| sd\_integrator | Calvin | The analog part of the ADC that keeps a running total of the input signal | Custom | High |
| sd\_comparator | Calvin | Decides "above or below?" each clock tick, producing the yes/no bit stream | Custom | Medium |

### Week-by-week plan

| Week | Dates | Blake | Calvin | Checkpoint |
| --- | --- | --- | --- | --- |
| 1 | Oct 19-25 | Spec, settings, interface; RP2040 link; models of ADC precision and fingerprint statistics | Install tools; dummy design through checks; sketch the comparator and oscillator cell | Interface agreed; dummy design passes |
| 2 | Oct 26-Nov 1 | Build the ADC's number-cruncher and the fingerprint logic, with tests | Draw and check the hand-made oscillator cell; sketch the ADC's analog front | Hand-made cell clean, or drop it |
| 3 | Nov 2-8 | Turn the digital design into layout; run it all on the FPGA with the RP2040 (board-parts ADC mode) | Draw the comparator and analog front | Analog front sims OK, or ship board-parts mode only |
| 4 | Nov 9-15 | RP2040 software for every mode | Put the chip together; whole-chip checks | Chip passes checks |
| 5 | Nov 16-22 | Mixed analog/digital simulations, docs | Simulations with real wiring | Freeze Nov 21 |
| 6 | Nov 23-29 | Fix check failures, submit | Same | Submitted |

### Tiers

- **Must:** std-cell PUF, CIC + external-RC mode.
- **Target:** custom RO PUF array.
- **Stretch:** on-chip integrator and comparator.

### Risks and difficulty

| What could go wrong | Who | Likelihood | Impact | Backup plan |
| --- | --- | --- | --- | --- |
| Calvin's analog ADC part takes too long | Calvin | Medium | Medium | The backup built from board parts works no matter what |
| Fingerprint results are hard to judge with only 2 chips | Blake | High | Low | Report how stable each chip's fingerprint is; comparing many chips needs more kits |
| Less impressive for Blake's power-industry goals | Blake | n/a | Medium | Pitch it as mixed-signal plus security; for Calvin it's the best pure-layout showcase (hand-drawn vs standard parts, measured on real chips) |

What's hard for each of you:

- **Blake:** moderate load, mostly familiar DSP/FPGA work.
- **Calvin:** a balanced analog load, and the integrator is the hard part.

## Option A-plus (recommended): Secure power monitor

A-plus keeps all of Option A's analog and adds a closed loop and an end-use story: an authenticated IoT power monitor. The sigma-delta measures a load's voltage and current, the RTL computes power and energy, a PWM output throttles the load at a power limit, and the PUF signs every reading. It fits the 20 h/week cap at about 90 Blake-hours with AI. It also builds a start on Option B, which could follow on a later shuttle.

**In plain words:** a chip that measures how much power a device is using, cuts the power back if it goes over a limit, and stamps every reading with the chip's own fingerprint so nobody can fake the numbers. Think of a smart electricity meter that can't be tampered with.

### What's added to Option A

| Module | Owner | What it does | Est. cells | No AI (h) | With AI (h) |
| --- | --- | --- | --- | --- | --- |
| ch2\_input | Blake + Calvin | Adds a second measurement (current) next to voltage, using cheap parts on the board or a small switch in front of the on-chip ADC | 20-40 | 4 | 3 |
| power\_energy | Blake | Multiplies voltage by current to get power, and adds it up over time to get energy used (like a kWh meter) | 150-250 | 12 | 6 |
| power\_limit\_pwm | Blake | Turns the load down when it uses more power than the set limit, ramps up gently at start, and shuts off on a fault | 150-250 | 10 | 6 |
| puf\_keygen | Blake | Reads the chip fingerprint several times and keeps only the bits that come out the same every time, to make a stable secret key | 100-200 | 8 | 5 |
| reading\_mac | Blake | Stamps each reading with a tag made from that key, so the receiver can prove the reading came from this chip and wasn't changed | 300-600 | 15 | 8 |
| Spec + learning | Blake | Choosing the tagging method and learning how to tune the power loop |  | 6 | 4 |

Totals, before tapeout:

- **Blake:** about 157 hours without AI, about 90 hours with AI (16.4 h/week, fits 20 h/week).
- **Calvin:** about 173 hours without AI, about 135 hours with AI (24.5 h/week). Only about 5 hours are new if the second channel uses external-RC mode.

The MAC is the area risk. If synthesis in week 2 shows it doesn't fit, sign readings with RP2040 firmware using the PUF-derived key read out over SPI, and keep only key generation on chip.

### Week-by-week plan

Blake's load stays around 13-19 hours a week with AI help. That keeps him under his 20-hour cap, with week 4 the busiest.

| Week | Dates | Blake (≈ hours with AI) | Calvin | Checkpoint (end of week) |
| --- | --- | --- | --- | --- |
| 1 | Oct 19-25 | (≈16 h) Write the spec, settings list, and pin list; agree the interface with Calvin; set up automated testing and AI templates; build the RP2040 link and settings panel with tests; simple models for ADC precision, power math, and fingerprint stability | Install tools; push a dummy design through Tiny Tapeout's checks; sketch the comparator and the hand-made oscillator cell | Interface agreed; dummy design passes; decide how the current input works (board parts vs on-chip switch) |
| 2 | Oct 26-Nov 1 | (≈17 h) Build the ADC's number-cruncher, the fingerprint logic, and the power/energy math, each with tests; first size check on the chip area | Draw and check the hand-made oscillator cell; sketch the ADC's analog front | Hand-made cell clean (or drop it); the design fits, or plan where to move the signing logic |
| 3 | Nov 2-8 | (≈16 h) Build the power-limit loop and the fingerprint key maker; run everything on the FPGA with the RP2040: measure a real load, throttle it at the limit | Draw the comparator and analog front | Power limiting works on the FPGA; analog front sims OK, or ship the board-parts mode only |
| 4 | Nov 9-15 | (≈19 h) Build the reading-signing logic (if it fits); full test run; turn the digital design into layout with Calvin | Put the chip together; whole-chip checks | Whole chip passes its checks; signed readings verify on the PC |
| 5 | Nov 16-22 | (≈13 h) Final simulations of the real gate-level design; write the docs and test plan | Whole-chip simulations with real wiring; fixes | Feature freeze Nov 21 |
| 6 | Nov 23-29 | (≈9 h) Fix anything Tiny Tapeout's checks flag; submit by Nov 25 | Same | Submitted; spare days until Nov 30 |

What you get at each stage:

- **End of week 1:** a proven link to the chip and a locked plan.
- **End of week 3:** a working power monitor and limiter on the FPGA. That's a demo you can show even before the chip exists.
- **End of week 4:** the full chip layout.
- **End of week 6:** the design submitted.

If a week runs long, the reading-signing logic is the first thing to move off the chip; the RP2040 can do the signing instead.

### Demo story

- **Measure:** the chip reads load V and I and reports power and energy over SPI.
- **Control:** set a power limit, then step the load up. The PWM loop throttles it and holds power at the limit.
- **Trust:** each reading carries a PUF-keyed tag, so the host can tell a reading from this chip apart from a spoofed one, and two chips give different tags.
- **Compare:** custom PUF cell vs standard-cell PUF reliability, and on-chip modulator vs external-RC accuracy.

### Career pitch

- **Blake:** "I built a secure power-monitor ASIC: sigma-delta metering, a closed-loop power limiter, and PUF-based device authentication, all FPGA-emulated before tapeout." Lands with power, metering, IoT, and hardware security teams.
- **Calvin:** "I laid out the sigma-delta integrator, comparator, and a custom matched PUF cell, and compared them with standard cells on silicon." Lands with analog layout and security IC teams.

### Tiers

- **Must:** Option A's must tier, plus power\_energy and the external-RC current channel.
- **Target:** power\_limit\_pwm, puf\_keygen, custom RO PUF cell.
- **Stretch:** reading\_mac on chip, on-chip integrator and comparator.

### Risks

| What could go wrong | Who | Likelihood | Impact | Backup plan |
| --- | --- | --- | --- | --- |
| The reading-signing logic is too big to fit on the chip | Blake | Medium | Low | Let the RP2040 do the signing instead, using the key from the chip |
| The precise ADC is too slow to control power quickly | Blake | Medium | Low | Only control slow loads (heaters, batteries, LEDs); fast control waits for Option B |
| The chip fingerprint reads differently when hot or cold | Blake | Medium | Medium | Read it several times and skip the bits that flip; test on both chips |
| Calvin's analog ADC part takes too long | Calvin | Medium | Medium | The backup built from board parts works no matter what |

## Option C (parked): SerDes-style transceiver

Option C is a serial link: an 8b/10b encoder/decoder, a PRBS (pseudo-random binary sequence) generator and checker, and a digital CDR, with Calvin's differential driver, receiver, and sampler. TT IO tops out around 50 MHz, so any real speed can only be shown with on-chip loopback. That makes it the highest-risk option and the hardest to demo, so it's parked.

**In plain words:** the hardware that sends data down a single wire very fast, like the inside of a USB or network port. Because Tiny Tapeout's pins are slow, we could only test the fast part by looping the signal back inside the chip.

&#91;embedded content: Option C block sketch: serial link with loopback\]

Three of the blocks are high-speed custom analog, which is why this option carries the most schedule risk.

### Module specs

| Module | Owner | What it does | Est. cells | Difficulty |
| --- | --- | --- | --- | --- |
| Common blocks | Blake | Talks to the RP2040 and stores settings | 500-850 | Low |
| enc\_8b10b / dec\_8b10b | Blake | Re-codes data so the wire never sits on one value too long, which helps the receiver stay in step | 200-350 | Low-medium |
| prbs\_gen / prbs\_chk | Blake | Sends a known pseudo-random test pattern and counts errors on the other end | 100-200 | Low |
| serializer / deserializer | Blake | Turns parallel data into a single fast bit stream, and back again | 100-200 | Medium |
| cdr\_digital | Blake | Works out the right moment to read each incoming bit, with no separate clock wire | 200-400 | High |
| tx\_driver | Calvin | Analog circuit that pushes bits onto the wire | Custom | High |
| rx\_sampler | Calvin | Analog circuit that reads each bit at exactly the right instant | Custom | High |
| phase\_gen | Calvin | Makes several copies of the clock, slightly offset, to choose read timing from | Custom | High |

### Week-by-week plan (compressed)

| Week | Dates | Blake | Calvin | Checkpoint |
| --- | --- | --- | --- | --- |
| 1 | Oct 19-25 | Spec, RP2040 link, data coding and test patterns | Tools; sketch the driver and sampler | Interface agreed |
| 2 | Oct 26-Nov 1 | Serial/parallel conversion, clock-recovery model; loop data through the FPGA's built-in fast ports | Sketch and simulate the multi-clock generator | Clock generator works in simulation |
| 3 | Nov 2-8 | Build clock recovery; turn into layout | Draw all three analog circuits | Layouts clean, or fall back to an all-digital link |
| 4-6 | Nov 9-29 | Put it together, simulate, document, submit | Put it together, simulate with real wiring, submit | Submitted |

### Risks

| What could go wrong | Who | Likelihood | Impact | Backup plan |
| --- | --- | --- | --- | --- |
| Three hard high-speed analog circuits in 5 weeks | Calvin | High | High | Fall back to a slower all-digital link over the normal pins |
| Can't measure true speed through Tiny Tapeout's slow pins | Both | High | Medium | Count errors inside the chip and read the count out |
| Weak fit for Blake's power career; strong but risky for Calvin's high-speed layout career | Blake | n/a | Medium | Better saved for a future shuttle |

## Other ideas considered

None of these beat B or D for Blake's power-supply career, or B and A for Calvin's layout career, within 5 weeks. A few work as add-on blocks or as ideas for a future shuttle.

| Idea | What it is | Why not shortlisted | Reuse value |
| --- | --- | --- | --- |
| TRNG | True random number generator from ring-oscillator jitter + NIST SP 800-90B health tests | Small; better as an add-on | Add-on to A or B if area allows |
| RO temperature sensor | Temperature from oscillator drift, digital calibration | Small | Add-on: die temperature telemetry for B |
| TDC time-of-flight | Delay-line TDC (time-to-digital converter), histogram, calibration | Good, but not power | Reuses B's delay line |
| BLDC motor controller | FOC, CORDIC, space-vector PWM | Thin analog; another power-electronics area | Future shuttle |
| Capacitance-to-digital | Relaxation-oscillator touch sensor | Low career value | None |
| Class-D audio amp | I2S input, noise-shaped PWM | Light layout, consumer focus | None |
| ADPLL | All-digital PLL (TDC + DCO + loop filter) | Too heavy for 5 weeks | Future shuttle |
| VCO-based ADC | Oscillator frequency vs input voltage | Needs analog pins; overlaps the SAR | None |
| LDO with digital trim | Low-dropout regulator | Analog-heavy, and the risk sits on Calvin | Future shuttle |

## After tapeout (Dec 2026 to mid-2027)

Silicon arrives around June 2027. The 6 months between submission and delivery are where the board, HIL correlation, and demo material come together, so the project keeps moving after Nov 30.

| Phase | When | Deliverable |
| --- | --- | --- |
| Board design | Dec 2026 | Power stage + PD sink + sense + aux rails; or premade half-bridge boards for a quick start |
| Board build | Jan 2027 | JLCPCB or premade boards; standard lead time is no longer critical |
| FPGA + real board | Feb-Mar 2027 | Same controller RTL on FPGA driving the real power stage; model-vs-hardware correlation |
| Demo material | Mar-Apr 2027 | Efficiency curves, CV/CC captures, SCPI scripts, write-up and video |
| Silicon bring-up | Jun-Jul 2027 | ID/scratch over SPI, then open loop on the external ADC, then closed loop, then SAR compare mode, then SAR in the loop |
| Publish | Summer 2027 | Repo, write-up, TT datasheet entry, resume update |

Bring-up order (Option B):

1. Power and SPI link: read the ID, write and read back the scratch register.
2. Gate signals on a scope with no power stage connected; check dead time.
3. Open loop into a resistive load from a current-limited bench supply.
4. Closed-loop CV on the external ADC, then CC, then the Pin limit.
5. SAR in compare mode, then hand the loop over to the SAR.
6. Delay-line fine dead time, then eff\_opt on, then the efficiency curve.
7. Switch input to a USB-C PD charger, and demo 5/9/20 V inputs.

## Open decisions for tonight

- [ ] Final option: B, D, A, or a B/D hybrid (multiphase buck controller + adapted SAR)
- [ ] Calvin's weekly hours through Nov 25 (B or B-lean needs about 20-24 h/week with AI help)
- [ ] Start on B-lean, with a full-B decision at the week 2 gate
- [ ] AI workflow: Claude Max for RTL, tests, and docs; CI/CD on GitHub Actions running in week 1
- [ ] Calvin agrees to the SAR plan: adapt tt06-sar vs the JKU 12-bit SAR vs external ADC only
- [ ] Keep the PUF on Option B, or give its area to telemetry and the efficiency optimizer
- [ ] Reference model and HIL tool: MATLAB/Simulink (HDL Coder license?) or Python
- [ ] PD source output (programmable charger mode): pinned for later, not in the first board
- [ ] Ask the TT Discord whether custom layout is allowed in a digital-template design larger than 2x2
- [ ] Order 2 dev kits and confirm the EUR 975 budget split
