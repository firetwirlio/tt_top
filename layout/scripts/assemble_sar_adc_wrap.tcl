# assemble_sar_adc_wrap.tcl (v2, the default since 2026-11-17) - build the SAR block (cell sar_adc_wrap) with the
# tt06-sar clock block SUNSAR_CAPT8B_CV turned on its side BESIDE the core, so
# the top of the block (y above ~209) stays free for the digital pin wiring.
#
# Run in the Magic console with sar_adc_wrap loaded (title bar = sar_adc_wrap):
#     source layout/scripts/assemble_sar_adc_wrap.tcl
# It first strips the wrapper back to the ADC core, so it can be re-run.
# Needs: sar_mux, sar_ref (narrow cap, see narrow_sar_ref_cap.tcl),
# sar_wrap_route2, and the tt06-sar cells (3 addpath lines).
#
# Floorplan (um, wrapper coordinates):
#   core            x   5 - 136    y   5 - 199.6   (unchanged)
#   mux             x 137.6 - 154.2  y 5.4 - 24.6  (unchanged)
#   wiring channel  x 140 - 145    y  85 - 209
#   clock block     x 146 - 170.8  y  83.3 - 199   (transposed)
#   VPWR / VGND     metal4 strips x 154-157 / 160-163, y 5 - 209 (outline trimmed 2026-11-22)
#   reference       resistors x 157.5 - 173, y 6 - 26; cap column x 171.6 - 187.5
#   outline         190 x 209 (was 190 x 225.76; top strip freed for digital cells)
#                   The GDS prBoundary (235/4) must be 190 x 209. Magic writes it
#                   doubled, so fix it in KLayout after export (never re-export
#                   with Magic for tapeout: it also re-derives urpm at 0.75 um).
#   pins            right edge (metal3): sar_data[7:0], sar_clk, sar_start,
#                   sar_done, sar_ch; bottom edge: in_iout, in_vout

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

# ---- 0. strip the wrapper back to the core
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

select cell $core
set cb [box values]
select clear
if {abs([lindex $cb 0] - 5.0) > 0.01 || abs([lindex $cb 1] - 5.0) > 0.01} {
    error "assemble_sar_adc_wrap: core is not at (5,5): $cb"
}
set ox 14.61; set oy 14.32          ;# core origin
set xip  [expr {$ox + 51.53}]       ;# SAR_IP drop
set xin  [expr {$ox + 60.55}]       ;# SAR_IN drop
set ytop [expr {$oy + 1.39}]

# ---- 1. power strips and bottom pins
set xvp 155.5; set xvg 161.5
pin VPWR metal4 154 5 157 209
pin VGND metal4 160 5 163 209
pin in_iout metal3 132 0 134 2
pin in_vout metal3 151 0 153 2

# ---- 2. mux and reference
set Mx 139.0; set My 11.2
set Rx 114.73; set Ry 173.4
place sar_mux XMUX [expr {$Mx - 1.4}] [expr {$My - 5.76}]
place sar_ref XREF [expr {$Rx + 42.805}] [expr {$Ry - 166.8}]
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

# Iout pin -> mux in_iout
set xa 136.8
wire metal3 0.4 133 1 $xa 1
v23 $xa 1
wire metal2 0.3 $xa 1 $xa [lindex $miin 1]
wire metal2 0.3 $xa [lindex $miin 1] {*}$miin
# Vout pin -> mux in_vout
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
# vref -> SAR_IN: metal2 from the vref stack, under the mux wiring, then metal3
set yv2 3.3
wire metal2 0.4 $rvref $sy $rvref $yv2
wire metal2 0.4 $rvref $yv2 $xvj $yv2
wire metal2 0.4 $xvj $yv2 $xvj $yhi
v23 $xvj $yhi
wire metal3 0.4 $xvj $yhi $xin $yhi
v23 $xin $yhi
wire metal2 0.6 $xin $yhi $xin $ytop
# sar_ch pin (bottom right) -> mux sel
lassign $msel x y
set xs2 155.2; set ysel 4.5
wire metal2 0.3 $x $y $xs2 $y
wire metal2 0.3 $xs2 $y $xs2 $ysel
v23 $xs2 $ysel
wire metal3 0.4 $xs2 $ysel 189.5 $ysel
pin sar_ch metal3 188 [expr {$ysel - 0.5}] 190 [expr {$ysel + 0.5}]
# front-end power: vdd bus (metal3, y = yvdd) and vss bus (y = yvss)
lassign $mvdd x y
v23 $x $y
wire metal3 0.6 136.6 $yvdd $rvdd $yvdd
v34 [expr {$xvp - 0.5}] $yvdd; v34 [expr {$xvp + 0.5}] $yvdd
lassign $mvss x y
v23 $x $y; v34 $x $y
wire metal4 0.6 $x $y $x $yvss
v34 $x $yvss
wire metal3 0.6 $x $yvss [expr {$xvg + 0.8}] $yvss
v34 [expr {$xvg - 0.5}] $yvss; v34 [expr {$xvg + 0.5}] $yvss
# reference vdd -> vdd bus; reference vss -> VGND strip
wire metal3 0.6 $rvdd $sy $rvdd $yvdd
set yrs 5.9
wire metal3 0.4 $rvss $sy $rvss $yrs
wire metal3 0.4 $rvss $yrs [expr {$xvg - 0.8}] $yrs
v34 [expr {$xvg - 0.5}] $yrs; v34 [expr {$xvg + 0.5}] $yrs

# ---- 3. tt06 wiring over the core, and the clock block on its side
box values 0 0 0 0
getcell sar_wrap_route2 child 0 0 parent 0 0
identify XROUTE
select clear

# clock block: transposed (local x -> up, local y -> right)
set Xl 146.0                 ;# local y = -3.94
set Y0 84.0                  ;# local x = 0
box values $Xl [expr {$Y0 - 0.665}] $Xl [expr {$Y0 - 0.665}]
getcell SUNSAR_CAPT8B_CV
identify XCAPT
sideways
clockwise 90
move to $Xl [expr {$Y0 - 0.665}]
set captbox [box values]
select clear
proc cX {ly} { global Xl; return [expr {$Xl + 3.94 + $ly}] }
proc cY {lx} { global Y0; return [expr {$Y0 + $lx}] }

# -- core data outputs D<7:0> -> clock block inputs, through the channel
set xpad [expr {$Xl + 0.17}]
set k 0
foreach {name xs lx} {
    D7 15.75 2.16   D6 36.87 23.04  D5 41.37 27.36  D4 62.17 48.24
    D3 66.47 52.56  D2 87.27 73.44  D1 91.67 77.76  D0 112.46 98.64 } {
    set yt [expr {202.5 + 0.7 * $k}]
    set xc [expr {140.3 + 0.45 * $k}]
    set yp [cY $lx]
    wire metal3 0.34 $xs 198.8 $xs $yt
    v23 $xs $yt
    wire metal2 0.3 $xs $yt $xc $yt
    if {$k % 2 == 0} {
        v23 $xc $yt
        wire metal3 0.3 $xc $yt $xc $yp
        v23 $xc $yp
    } else {
        v12 $xc $yt
        wire metal1 0.3 $xc $yt $xc $yp
        v12 $xc $yp
    }
    wire metal2 0.3 $xc $yp $xpad $yp
    incr k
}
# -- sar_start -> clock block ENABLE (metal3 pad on its left edge)
set xe 143.9; set ye 202.5
set ypE [cY 102.96]
wire metal3 0.3 $xpad $ypE $xe $ypE
wire metal3 0.3 $xe $ypE $xe $ye
v23 $xe $ye
wire metal2 0.3 $xe $ye 189.2 $ye
v23 189.2 $ye
pin sar_start metal3 188 [expr {$ye - 0.5}] 190 [expr {$ye + 0.5}]
# -- CK_SAMPLE, EN, CK_SAMPLE_BSSW: clock block top end -> core
set ypt [expr {[cY 112.32] + 0.4}]
foreach {name xs yt ly from} {
    CK_SAMPLE       128.9  200.4 11.88 m3
    EN              133.27 201.1 13.64 m3
    CK_SAMPLE_BSSW  135.83 201.8 18.04 m1 } {
    set xp [cX $ly]
    if {$from eq "m3"} {
        wire metal3 0.34 $xs 198.3 $xs $yt
        v23 $xs $yt
    } else {
        wire metal1 0.34 $xs 199.3 $xs $yt
        v12 $xs $yt
    }
    wire metal2 0.3 $xs $yt $xp $yt
    wire metal2 0.3 $xp $yt $xp $ypt
}
# -- DONE: core -> clock block DONE rail (li, left side) and the sar_done pin
set yd 208.1
set xdn [cX -0.89]
wire metal3 0.34 114.37 199.2 114.37 $yd
v23 114.37 $yd
wire metal2 0.3 114.37 $yd 189.2 $yd
v12 $xdn $yd
wire metal1 0.3 $xdn $yd $xdn 199.0
rect locali [expr {$xdn - 0.17}] [expr {[cY 113.0]}] [expr {$xdn + 0.17}] 199.3
sq mcon $xdn 199.0 0.17
sq metal1 $xdn 199.0 0.3 0.4
v23 189.2 $yd
pin sar_done metal3 188 [expr {$yd - 0.5}] 190 [expr {$yd + 0.5}]

# -- clock block outputs -> pins on the right edge
set xo [expr {$Xl + 24.1}]
foreach {name lx} {
    sar_data[7] 4.32   sar_data[6] 20.88  sar_data[5] 29.52  sar_data[4] 46.08
    sar_data[3] 54.72  sar_data[2] 71.28  sar_data[1] 79.92  sar_data[0] 96.48 } {
    set y [cY $lx]
    wire metal2 0.34 $xo $y 189.2 $y
    v23 189.2 $y
    pin $name metal3 188 [expr {$y - 0.5}] 190 [expr {$y + 0.5}]
}
set y [cY 102.96]
v23 $xo $y
wire metal2 0.34 $xo $y 189.2 $y
v23 189.2 $y
pin sar_clk metal3 188 [expr {$y - 0.5}] 190 [expr {$y + 0.5}]

# ---- 4. power
# clock block: its metal3 power bars -> the metal4 strips above it
foreach lx {8.2 17.0 33.4 42.2 58.6 67.4 83.8 92.6 109.0} {
    v34 [expr {$xvp - 0.5}] [cY $lx]; v34 [expr {$xvp + 0.5}] [cY $lx]
}
foreach lx {4.24 20.96 29.44 46.16 54.64 71.36 79.84 96.56} {
    v34 [expr {$xvg - 0.5}] [cY $lx]; v34 [expr {$xvg + 0.5}] [cY $lx]
}
# core VPWR: tt06 top rails (metal4, y 195 - 198.2) -> straight to the VPWR strip
rect metal4 122.1 194.99 157.0 198.2
# core VPWR bottom rail (metal4, y ~7.6) -> metal3 -> vdd bus
v34 131.0 7.58
wire metal3 0.6 131.0 7.58 136.6 7.58
wire metal3 0.4 136.6 7.58 136.6 $yvdd
# core VGND: right-side metal4 rail (x 135.1 - 137.6) -> metal3 strap -> VGND strip
set ygs 60.0
foreach dy {-0.4 0.4} {
    v34 135.9 [expr {$ygs + $dy}]; v34 136.8 [expr {$ygs + $dy}]
    v34 [expr {$xvg - 0.5}] [expr {$ygs + $dy}]; v34 [expr {$xvg + 0.5}] [expr {$ygs + $dy}]
}
wire metal3 0.8 135.9 $ygs [expr {$xvg + 0.5}] $ygs

# ---- 5. via3 enclosure pads
# Nine via3 cuts in the core need wider metal3 around them (KLayout via3.5:
# 0.09 um on two adjacent edges). tt06-sar's own top cell has these pads; the
# wrapper must add them too or the TT precheck (KLayout BEOL) fails.
# Same pads as fix_via3_enclosure.tcl (tt06 top pads shifted by +2.37, +1.08).
foreach p {
    {76.61 38.53 77.10 39.66} {76.60 19.76 77.15 20.90}
    {63.89 38.52 64.40 39.65} {63.90 19.77 64.45 20.91}
    {117.53 113.51 118.10 114.71} {116.11 113.51 116.68 114.71}
} { rect metal3 {*}$p }

select clear
box values 0 0 0 0
puts "assemble_sar_adc_wrap: done (clock block at $captbox)"
