# place_sar_front_end.tcl - put the front end (sar_mux + sar_ref) into sar_adc_wrap
# and wire it to the ADC core, the wrapper pins and the VPWR/VGND strips.
# Run ONCE in Magic with sar_adc_wrap loaded (title bar must say sar_adc_wrap):
#     source layout/scripts/place_sar_front_end.tcl
# Floorplan (um, wrapper coordinates):
#   mux  at x ~137.6-154.2, y ~5.4-24.6 (just above the in_vout / in_iout pins)
#   ref  at x ~141-175,     y ~26.8-225.0 (capacitor stays left of VPWR at x 176)
#   two met3 tracks under the core (y 2.6 and 3.5) carry mux out -> SAR_IP and
#   vref -> SAR_IN, with met2 drops into the core like tt06 does.
# Nets: in_vout, in_iout, sel pins -> mux; vdd -> VPWR, vss -> VGND.

units microns
snap internal

set core SUNSAR_SAR8B_CV_0   ;# instance name of the ADC core in the wrapper

proc rect {layer x1 y1 x2 y2} {
    box values [expr {min($x1,$x2)}] [expr {min($y1,$y2)}] [expr {max($x1,$x2)}] [expr {max($y1,$y2)}]
    paint $layer
}
proc sq {layer x y w {h ""}} {
    if {$h eq ""} { set h $w }
    rect $layer [expr {$x - $w/2.0}] [expr {$y - $h/2.0}] [expr {$x + $w/2.0}] [expr {$y + $h/2.0}]
}
# wire on layer from (x1,y1) to (x2,y2), horizontal or vertical, width w
proc wire {layer w x1 y1 x2 y2} {
    set h [expr {$w / 2.0}]
    rect $layer [expr {min($x1,$x2) - $h}] [expr {min($y1,$y2) - $h}] \
                [expr {max($x1,$x2) + $h}] [expr {max($y1,$y2) + $h}]
}
proc v23 {x y} { sq metal2 $x $y 0.5 0.6; sq metal3 $x $y 0.6; sq via2 $x $y 0.4 }
proc v34 {x y} { sq metal3 $x $y 0.6; sq metal4 $x $y 0.6; sq via3 $x $y 0.4 }
proc place {cellname inst llx lly} {
    box values $llx $lly $llx $lly
    getcell $cellname
    identify $inst
    move to $llx $lly
    select clear
}

# ---- core input pins (from the tt06-sar core geometry)
select cell $core
set cb [box values]
select clear
set ox [expr {[lindex $cb 0] + 9.61}]
set oy [expr {[lindex $cb 1] + 9.32}]
set xip  [expr {$ox + 51.53}]   ;# SAR_IP met2 drop centre
set xin  [expr {$ox + 60.55}]   ;# SAR_IN met2 drop centre
set ytop [expr {$oy + 1.39}]    ;# top of the drops (touches the core pin)

# ---- place the two cells (local origins at Mx,My and Rx,Ry)
set Mx 139.0; set My 11.2
set Rx 101.0; set Ry 193.6
place sar_mux XMUX [expr {$Mx - 1.4}] [expr {$My - 5.76}]
place sar_ref XREF [expr {$Rx + 40.0}] [expr {$Ry - 166.8}]

# mux pins (metal2), from build_sar_mux.tcl
set mvin  [list [expr {$Mx - 0.22}] [expr {$My - 2.4}]]
set mout  [list [expr {$Mx + 12.0}] [expr {$My - 3.2}]]
set miin  [list [expr {$Mx + 13.0}] [expr {$My - 4.0}]]
set msel  [list [expr {$Mx + 15.0}] [expr {$My + 3.2}]]
set mvss  [list [expr {$Mx - 1.2}]  [expr {$My - 5.6}]]
set mvdd  [list [expr {$Mx - 1.2}]  [expr {$My + 13.2}]]
# ref pins (metal3 stacks), from wire_sar_ref.tcl on the committed sar_ref
set sy    [expr {$Ry - 165.6}]
set rvdd  [expr {$Rx + 44.005}]
set rvref [expr {$Rx + 55.455}]
set rvss  [expr {$Rx + 72.855}]

# tracks
set ylo 2.6        ;# mux out -> SAR_IP
set yhi 3.5        ;# vref    -> SAR_IN
set xvj [expr {$Mx + 8.0}]    ;# vref met4 drop x
set yvdd [lindex $mvdd 1]     ;# vdd met3 bus
set yvss [expr {$yvdd + 1.6}] ;# vss met3 bus
set xvp 177.5      ;# VPWR strip via x
set xvg 182.5      ;# VGND strip via x

# ---- in_vout pin -> mux in_vout
set xa 136.8
wire metal3 0.4 133 1 $xa 1
v23 $xa 1
wire metal2 0.3 $xa 1 $xa [lindex $mvin 1]
wire metal2 0.3 $xa [lindex $mvin 1] {*}$mvin

# ---- in_iout pin -> mux in_iout
lassign $miin x y
v23 $x $y
wire metal3 0.4 $x 1 $x $y
wire metal3 0.4 152 1 $x 1

# ---- mux out -> SAR_IP (met4 drop, met3 track, met2 into core)
lassign $mout x y
v23 $x $y; v34 $x $y
wire metal4 0.6 $x $y $x $ylo
v34 $x $ylo
wire metal3 0.4 $x $ylo $xip $ylo
v23 $xip $ylo
wire metal2 0.6 $xip $ylo $xip $ytop
rect metal2 [expr {$xip - 0.3}] [expr {$ytop - 0.3}] [expr {$xip + 0.3}] $ytop

# ---- vref -> SAR_IN
wire metal4 0.6 $rvref $sy $xvj $sy
wire metal4 0.6 $xvj $sy $xvj $yhi
v34 $xvj $yhi
wire metal3 0.4 $xvj $yhi $xin $yhi
v23 $xin $yhi
wire metal2 0.6 $xin $yhi $xin $ytop

# ---- sel pin -> mux sel
lassign $msel x y
v23 $x $y
wire metal3 0.4 $x $y 186.5 $y
wire metal3 0.4 186.5 $y 186.5 101
wire metal3 0.4 186.5 101 189 101

# ---- power: buses on met3 to the met4 strips
lassign $mvdd x y
v23 $x $y
wire metal3 0.4 $x $yvdd $xvp $yvdd
v34 $xvp $yvdd
lassign $mvss x y
v23 $x $y; v34 $x $y
wire metal4 0.6 $x $y $x $yvss
v34 $x $yvss
wire metal3 0.4 $x $yvss $xvg $yvss
v34 $xvg $yvss
# ref vdd / vss down to the buses
v34 $rvdd $sy
wire metal4 0.6 $rvdd $sy $rvdd $yvdd
v34 $rvdd $yvdd
wire metal4 0.6 $rvss $sy $rvss $yvss
v34 $rvss $yvss

select clear
box values 0 0 0 0
puts "place_sar_front_end: done"
