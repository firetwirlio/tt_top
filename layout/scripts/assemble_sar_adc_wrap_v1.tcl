# assemble_sar_adc_wrap_v1.tcl - RETIRED (v1 layout, clock block on top of the core).
# Kept for reference only; the default is assemble_sar_adc_wrap.tcl (v2).
# Old header: finish the SAR block (cell sar_adc_wrap).
# Run ONCE in Magic on the wrapper that holds only the ADC core and the pins
# (the backup made before the front end was placed), title bar = sar_adc_wrap:
#     source layout/scripts/assemble_sar_adc_wrap_v1.tcl
# Needs these cells next to it: sar_mux, sar_ref, sar_wrap_route (+ their parts),
# and the tt06-sar cells (addpath) incl. SUNSAR_CAPT8B_CV.
#
# What it does (um, wrapper coordinates):
#   1. pins: Vout on ua[0] side (in_vout at x 151-153), Iout on ua[1] side
#      (in_iout at x 132-134); sel -> sar_ch; old clk/DONE/D[] pins removed,
#      new sar_start, sar_done, sar_data[7:0], sar_clk pins at the top right.
#   2. front end: mux (x 137.6-154.2, y 5.4-24.6), reference (x 141-175,
#      y 26.8-225.0); mux out -> SAR_IP, vref -> SAR_IN under the core.
#   3. tt06-sar clock block SUNSAR_CAPT8B_CV on top of the core, same spot as
#      in tt06, plus tt06's own wiring between them (cell sar_wrap_route).
#   4. power: core + clock block + front end to the VPWR / VGND strips.

units microns
snap internal

set core SUNSAR_SAR8B_CV_0

proc rect {layer x1 y1 x2 y2} {
    box values [expr {min($x1,$x2)}] [expr {min($y1,$y2)}] [expr {max($x1,$x2)}] [expr {max($y1,$y2)}]
    paint $layer
}
proc sq {layer x y w {h ""}} {
    if {$h eq ""} { set h $w }
    rect $layer [expr {$x - $w/2.0}] [expr {$y - $h/2.0}] [expr {$x + $w/2.0}] [expr {$y + $h/2.0}]
}
proc wire {layer w x1 y1 x2 y2} {
    set h [expr {$w / 2.0}]
    rect $layer [expr {min($x1,$x2) - $h}] [expr {min($y1,$y2) - $h}] \
                [expr {max($x1,$x2) + $h}] [expr {max($y1,$y2) + $h}]
}
proc v12 {x y} { sq metal1 $x $y 0.32 0.4; sq metal2 $x $y 0.32 0.4; sq via1 $x $y 0.26 }
proc v23 {x y} { sq metal2 $x $y 0.5 0.6; sq metal3 $x $y 0.6; sq via2 $x $y 0.4 }
proc v34 {x y} { sq metal3 $x $y 0.6; sq metal4 $x $y 0.6; sq via3 $x $y 0.4 }
proc place {cellname inst llx lly} {
    box values $llx $lly $llx $lly
    getcell $cellname
    identify $inst
    move to $llx $lly
    select clear
}
proc pin {name layer x1 y1 x2 y2} {
    box values $x1 $y1 $x2 $y2
    paint $layer
    label $name c $layer
    port make
}
proc droppin {x1 y1 x2 y2} {
    box values $x1 $y1 $x2 $y2
    erase labels
    erase metal3
}

# ---- 1. pins
droppin 132 0 134 2
droppin 151 0 153 2
for {set y 100} {$y <= 150} {incr y 5} { droppin 188 $y 190 [expr {$y + 2}] }
pin in_iout metal3 132 0 134 2
pin in_vout metal3 151 0 153 2
pin sar_ch  metal3 188 100 190 102

# ---- 2. front end (same floorplan as place_sar_front_end.tcl, inputs swapped)
select cell $core
set cb [box values]
select clear
set ox [expr {[lindex $cb 0] + 9.61}]
set oy [expr {[lindex $cb 1] + 9.32}]
set xip  [expr {$ox + 51.53}]
set xin  [expr {$ox + 60.55}]
set ytop [expr {$oy + 1.39}]

set Mx 139.0; set My 11.2
set Rx 101.0; set Ry 193.6
place sar_mux XMUX [expr {$Mx - 1.4}] [expr {$My - 5.76}]
place sar_ref XREF [expr {$Rx + 40.0}] [expr {$Ry - 166.8}]
set mvin  [list [expr {$Mx + 11.0}] [expr {$My - 2.4}]]
set mout  [list [expr {$Mx + 12.0}] [expr {$My - 3.2}]]
set miin  [list [expr {$Mx + 3.58}] [expr {$My - 4.0}]]
set msel  [list [expr {$Mx + 15.0}] [expr {$My + 3.2}]]
set mvss  [list [expr {$Mx - 1.2}]  [expr {$My - 5.6}]]
set mvdd  [list [expr {$Mx - 1.2}]  [expr {$My + 13.2}]]
set sy    [expr {$Ry - 165.6}]
set rvdd  [expr {$Rx + 44.005}]
set rvref [expr {$Rx + 55.455}]
set rvss  [expr {$Rx + 72.855}]
set ylo 2.6; set yhi 3.5
set xvj [expr {$Mx + 8.0}]
set yvdd [lindex $mvdd 1]
set yvss [expr {$yvdd + 1.6}]
set xvp 177.5; set xvg 182.5

# Iout pin (x 132-134) -> mux in_iout (met2 track at My-4.0)
set xa 136.8
wire metal3 0.4 133 1 $xa 1
v23 $xa 1
wire metal2 0.3 $xa 1 $xa [lindex $miin 1]
wire metal2 0.3 $xa [lindex $miin 1] {*}$miin
# Vout pin (x 151-153) -> mux in_vout (met2 track at My-2.4)
set xb 152.0
lassign $mvin x y
wire metal3 0.4 $xb 1 $xb $y
v23 $xb $y
wire metal2 0.3 $x $y $xb $y
# mux out -> SAR_IP
lassign $mout x y
v23 $x $y; v34 $x $y
wire metal4 0.6 $x $y $x $ylo
v34 $x $ylo
wire metal3 0.4 $x $ylo $xip $ylo
v23 $xip $ylo
wire metal2 0.6 $xip $ylo $xip $ytop
# vref -> SAR_IN
wire metal4 0.6 $rvref $sy $xvj $sy
wire metal4 0.6 $xvj $sy $xvj $yhi
v34 $xvj $yhi
wire metal3 0.4 $xvj $yhi $xin $yhi
v23 $xin $yhi
wire metal2 0.6 $xin $yhi $xin $ytop
# sar_ch pin -> mux sel
lassign $msel x y
v23 $x $y
wire metal3 0.4 $x $y 186.5 $y
wire metal3 0.4 186.5 $y 186.5 101
wire metal3 0.4 186.5 101 189 101
# front-end power
lassign $mvdd x y
v23 $x $y
wire metal3 0.4 136.6 $yvdd $xvp $yvdd
v34 $xvp $yvdd
lassign $mvss x y
v23 $x $y; v34 $x $y
wire metal4 0.6 $x $y $x $yvss
v34 $x $yvss
wire metal3 0.4 $x $yvss $xvg $yvss
v34 $xvg $yvss
v34 $rvdd $sy
wire metal4 0.6 $rvdd $sy $rvdd $yvdd
v34 $rvdd $yvdd
wire metal4 0.6 $rvss $sy $rvss $yvss
v34 $rvss $yvss

# ---- 3. clock block + tt06 wiring (positions relative to the core)
place SUNSAR_CAPT8B_CV XCAPT [expr {$ox - 0.71 - 0.665}] [expr {$oy + 188.33 - 3.94}]
set cx [expr {$ox - 0.71}]
set cy [expr {$oy + 188.33}]
box values 0 0 0 0
getcell sar_wrap_route child 0 0 parent 0 0
identify XROUTE
select clear
# shift of the route cell if the core is not at (5,5)
set dx [expr {$ox - 14.61}]; set dy [expr {$oy - 14.32}]
if {abs($dx) > 0.001 || abs($dy) > 0.001} {
    select cell XROUTE
    move by $dx $dy
    select clear
}

# fill five tiny met2 notches where tt06's wiring meets the clock-block pins
foreach {x1 y1 x2 y2} {16.21 199.05 16.485 199.195  41.41 199.05 41.68 199.59
                       62.29 199.05 62.5 199.265    66.61 199.05 66.8 199.265
                       91.81 199.05 92.0 199.265} {
    rect metal2 [expr {$x1 + $dx}] [expr {$y1 + $dy}] [expr {$x2 + $dx}] [expr {$y2 + $dy}]
}

# clock-block outputs (DO<7:0>, CKS) -> met4 tracks over the block -> met3 -> pins
set xdrop 139.45
# crossings over the reference cap (metal3/metal4 plates) run on metal2,
# then step up to the metal3 pins at x = xpin
set xpin 189.2
set ystack [expr {$cy + 21.25}]
set ty 206.0
set k 0
foreach {name lx layer} {
    sar_data[7] 4.32 metal2  sar_data[6] 20.88 metal2  sar_data[5] 29.52 metal2
    sar_data[4] 46.08 metal2 sar_data[3] 54.72 metal2  sar_data[2] 71.28 metal2
    sar_data[1] 79.92 metal2 sar_data[0] 96.48 metal2  sar_clk 103.28 metal3 } {
    set x [expr {$cx + $lx}]
    set y [expr {$ty + 1.6 * $k + $dy}]
    if {$layer eq "metal2"} {
        rect metal2 [expr {$x - 0.25}] [expr {$cy + 19.9}] [expr {$x + 0.25}] [expr {$ystack + 0.3}]
        v23 $x $ystack
    } else {
        rect metal3 [expr {$x - 0.3}] [expr {$cy + 19.9}] [expr {$x + 0.3}] [expr {$ystack + 0.3}]
    }
    v34 $x $ystack
    wire metal4 0.6 $x $ystack $x $y
    wire metal4 0.6 $x $y $xdrop $y
    v34 $xdrop $y
    v23 $xdrop $y
    wire metal2 0.4 $xdrop $y $xpin $y
    v23 $xpin $y
    pin $name metal3 188 [expr {$y - 0.5}] 190 [expr {$y + 0.5}]
    incr k
}
# sar_start -> clock block ENABLE (tt06 met2 run ends at the core edge)
set ye [expr {197.98 + $dy}]
wire metal2 0.34 [expr {135.4 + $dx}] $ye $xpin $ye
v23 $xpin $ye
pin sar_start metal3 188 [expr {$ye - 0.5}] 190 [expr {$ye + 0.5}]
# sar_done: from tt06's DONE met1 stub
set yd [expr {201.76 + $dy}]
wire metal1 0.34 [expr {138.9 + $dx}] $yd $xdrop $yd
v12 $xdrop $yd
wire metal2 0.4 $xdrop $yd $xpin $yd
v23 $xpin $yd
pin sar_done metal3 188 [expr {$yd - 0.5}] 190 [expr {$yd + 0.5}]

# ---- 4. power for core + clock block
# VPWR: tt06 top rails (met4, y ~195-198) -> right -> down -> met3 strap -> VPWR strip
rect metal4 [expr {122.1 + $dx}] [expr {194.99 + $dy}] [expr {139.5 + $dx}] [expr {198.2 + $dy}]
wire metal4 0.8 [expr {139.0 + $dx}] [expr {198.0 + $dy}] [expr {139.0 + $dx}] [expr {186.0 + $dy}]
v34 [expr {139.0 + $dx}] [expr {186.0 + $dy}]
v23 [expr {139.0 + $dx}] [expr {186.0 + $dy}]
wire metal2 1.0 [expr {139.0 + $dx}] [expr {186.0 + $dy}] $xvp [expr {186.0 + $dy}]
v23 $xvp [expr {186.0 + $dy}]
v34 $xvp [expr {186.0 + $dy}]
# VGND: tt06 right-side met4 rail -> met3 strap -> VGND strip
v34 [expr {136.35 + $dx}] [expr {189.0 + $dy}]
v23 [expr {136.35 + $dx}] [expr {189.0 + $dy}]
wire metal2 1.0 [expr {136.35 + $dx}] [expr {189.0 + $dy}] $xvg [expr {189.0 + $dy}]
v23 $xvg [expr {189.0 + $dy}]
v34 $xvg [expr {189.0 + $dy}]
# VPWR bottom rail (met4, y ~7.6) -> met3 -> up to the front-end vdd bus
v34 [expr {131.0 + $dx}] [expr {7.58 + $dy}]
wire metal3 0.6 [expr {131.0 + $dx}] [expr {7.58 + $dy}] 136.6 [expr {7.58 + $dy}]
wire metal3 0.4 136.6 [expr {7.58 + $dy}] 136.6 $yvdd

select clear
box values 0 0 0 0
puts "assemble_sar_adc_wrap: done"
