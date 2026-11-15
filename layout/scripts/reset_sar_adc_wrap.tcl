# Strip sar_adc_wrap back to the SAR core plus VPWR/VGND strips, so
# assemble_sar_adc_wrap.tcl can be run on a clean wrapper.
# Run in the Magic console with sar_adc_wrap loaded.
# reset_sar_adc_wrap.tcl - strip sar_adc_wrap back to the ADC core + power strips,
# so assemble_sar_adc_wrap.tcl can be run on it. Keeps the core instance and the
# outline (FIXED_BBOX); removes every other instance and all wires/pins drawn in
# the wrapper itself, then redraws the VPWR / VGND strips (met4, full height).
# Run in Magic with sar_adc_wrap loaded:   source layout/scripts/reset_sar_adc_wrap.tcl

units microns
snap internal
set core SUNSAR_SAR8B_CV_0

foreach inst {XMUX XREF XCAPT XROUTE} {
    if {![catch {select cell $inst}]} {
        if {[llength [what -list]] > 0} { delete }
    }
    select clear
}
box values -5 -5 195 230
erase labels
erase
select clear
foreach {name x1 x2} {VPWR 176 179 VGND 181 184} {
    box values $x1 0 $x2 225.76
    paint metal4
    label $name c metal4
    port make
}
select cell $core
puts "reset_sar_adc_wrap: done (core at [box values])"
select clear
