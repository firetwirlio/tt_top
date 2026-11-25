# SAR macro in the TT top level (draft, 2026-11-25)

Branch `claude/project-thread-s7180k`. It has Blake's `rtl/resize-2x2` (round 3) and Calvin's `calvin/sar-front-end` merged in, plus the changes below. **Not yet run through LibreLane** (no LibreLane in Calvin's agent container), so treat the config part as a draft for Blake's flow.

## 1. Netlist: `rtl/src/tt_um_cdbn_psu/tt_um_cdbn_psu.vhd`
- `sar_adc_wrap` is declared as a component with no entity, so GHDL treats it as a black box. `scripts/vhdl2v.sh` emits it as instance `sar` (checked with GHDL 4.1: the netlist has `sar_adc_wrap sar (...)`).
- core_top's `sar_clk`, `sar_start`, `sar_ch`, `sar_done` and `sar_data` now go to the macro instead of being tied off.
- `ua[0]` goes to `in_vout` and `ua[1]` to `in_iout`. `ua` stays `in` in VHDL, as before.

## 2. LibreLane config: `layout/digital/tt_um_cdbn_psu/config.yaml` (appended block)
- `MACROS`: the GDS, LEF and spice from `layout/`, instance `sar` at (0, 0), orientation N.
- `RSZ_DONT_TOUCH_RX`: no buffers or resizing on `ua[0]` and `ua[1]`.
- `PDN_OBSTRUCTIONS`: no digital met4 stripes over x 0-190.
- `ROUTING_OBSTRUCTIONS`: keep met4 off the two power-strip columns above the macro.

## 3. Power and analog hookup: `layout/scripts/sar_top_hookup.py` (run on the final top GDS)
- **Power.** The macro's VPWR (x 154-157) and VGND (x 160-163) met4 strips end at y 209, because the outline was trimmed. TT power pins must run from y 5 to 220.76, like the template's stripes. The script draws met4 VDPWR/VGND strips on the same x from y 5 to 220.76 and marks them as pins. A met4-only PDN can't via onto same-layer macro pins, which is why this isn't done with `PDN_MACRO_CONNECTIONS`.
- **ua.** Two via3 cuts per pin join the ua met4 pin to the SAR's met3 input right above it. Use `--no-ua` if the router already made that connection.
- **Checked:** on a dummy top (template outline, ua[0]/ua[1] pins, SAR at 0,0), TT Magic DRC and KLayout FEOL/BEOL/offgrid all gave 0.
- The final LEF for TT must list the two new VDPWR/VGND strips as pins. If the flow writes the LEF before this step, re-run the LEF write (Magic `lef write -hide -pinonly`, as in TT's template script).

## Open, for Blake
1. Run `make harden` on this branch. Does LibreLane accept the MACROS block and the macro at (0, 0), which is outside the core margins?
2. Does the router connect `ua[0]`/`ua[1]` to the macro pins on its own? If it does, run the hookup script with `--no-ua`.
3. Where should the hookup step go: a post-step in `scripts/harden.sh`, or by hand before `make export`?
4. LVS: the macro's spice is `layout/spice/sar_adc_wrap.spice`. Its power pins are VPWR/VGND, and they join VDPWR/VGND through the strips.
