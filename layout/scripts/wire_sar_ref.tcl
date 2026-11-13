# wire_sar_ref.tcl - wire the 1.2 V reference (R1, R2, C1) inside cell sar_ref.
# Run in Magic with sar_ref loaded:   source wire_sar_ref.tcl
# Positions are taken from the placed instances at run time.
# Nets: vdd = R1 top; vref = R1 bottom + R2 top + C1 top plate;
#       vss = R2 bottom + both guard rings + C1 bottom plate.
# Pins vdd, vref, vss end up on metal3 below the capacitor.

units microns
snap internal

proc rect {layer x1 y1 x2 y2} {
    box values $x1 $y1 $x2 $y2
    paint $layer
}
# square of size s centred on x,y
proc sq {layer x y s} {
    set h [expr {$s / 2.0}]
    rect $layer [expr {$x - $h}] [expr {$y - $h}] [expr {$x + $h}] [expr {$y + $h}]
}
# metal1 -> metal2 via at x,y
proc v12 {x y} {
    sq metal1 $x $y 0.40
    sq metal2 $x $y 0.40
    sq via1   $x $y 0.26
}
# metal2 wire (horizontal or vertical), width w
proc m2 {x1 y1 x2 y2 {w 0.40}} {
    set h [expr {$w / 2.0}]
    rect metal2 [expr {min($x1,$x2) - $h}] [expr {min($y1,$y2) - $h}] \
                [expr {max($x1,$x2) + $h}] [expr {max($y1,$y2) + $h}]
}
proc m1 {x1 y1 x2 y2 {w 0.30}} {
    set h [expr {$w / 2.0}]
    rect metal1 [expr {min($x1,$x2) - $h}] [expr {min($y1,$y2) - $h}] \
                [expr {max($x1,$x2) + $h}] [expr {max($y1,$y2) + $h}]
}
# stack from metal2 up to metal3 (top=3), metal4 (4) or metal5 (5) at x,y
proc stack {x y top} {
    sq metal2 $x $y 2.4
    sq metal3 $x $y 2.4
    sq via2   $x $y 1.6
    if {$top >= 4} {
        sq metal4 $x $y 2.4
        sq via3   $x $y 1.6
    }
    if {$top >= 5} {
        sq metal5 $x $y 2.4
        sq via4   $x $y 1.6
    }
}
proc centre {inst} {
    select cell $inst
    set b [box values]
    select clear
    return [list [expr {([lindex $b 0] + [lindex $b 2]) / 2.0}] \
                 [expr {([lindex $b 1] + [lindex $b 3]) / 2.0}] $b]
}

lassign [centre R1] r1x r1y
lassign [centre R2] r2x r2y
lassign [centre C1] cx cy cb
set cbot [lindex $cb 1]

# Terminal pad centres (metal1), offsets from the resistor centre (generator geometry)
set r1top [expr {$r1y + 2.03}]
set r1bot [expr {$r1y - 2.03}]
set r2top [expr {$r2y + 3.08}]
set r2bot [expr {$r2y - 3.08}]
# guard-ring bottom bars (local interconnect), centre y
set g1y [expr {$r1y - 3.68}]
set g2y [expr {$r2y - 4.695}]

# Stack positions below the capacitor
set sy   [expr {$cbot - 5.0}]
set xvdd  [expr {$r1x - 2.0}]
set xvref [expr {$cx - 1.345}]           ;# under C1's top-plate metal5 centre strip
set xvss  [expr {$r2x + 3.0}]
set xrail [expr {[lindex $cb 2] - 0.745}]  ;# C1 bottom-plate metal5 rail centre

# --- vdd: R1 top -> left -> down to stack
v12 $r1x $r1top
m2 $r1x $r1top $xvdd $r1top
m2 $xvdd $r1top $xvdd $sy
stack $xvdd $sy 3

# --- vref: R1 bottom -> R2 top, and down to stack -> metal5 -> C1 top plate
v12 $r1x $r1bot
v12 $r2x $r2top
m2 $r1x $r1bot $xvref $r1bot
m2 $xvref $r1bot $xvref $r2top
m2 $xvref $r2top $r2x $r2top
m2 $xvref $r1bot $xvref $sy
stack $xvref $sy 5
rect metal5 [expr {$xvref - 0.8}] $sy [expr {$xvref + 0.8}] [expr {$cbot + 3.0}]

# --- vss: R2 bottom -> right -> down -> to stack under the bottom-plate rail
v12 $r2x $r2bot
m2 $r2x $r2bot $xvss $r2bot
m2 $xvss $r2bot $xvss $sy
m2 $xvss $sy $xrail $sy
stack $xrail $sy 5
rect metal5 [expr {$xrail - 0.8}] $sy [expr {$xrail + 0.8}] [expr {$cbot + 1.0}]

# guard rings -> metal1 strap -> vss
set m1x [expr {$r1x + 0.585}]
set m2x [expr {$r2x + 0.585}]
sq mcon $m1x $g1y 0.17
sq mcon $m2x $g2y 0.17
set gy [expr {($g1y + $g2y) / 2.0}]
m1 $m1x $g1y $m1x $gy 0.29
m1 $m2x $g2y $m2x $gy 0.29
m1 $m1x $gy $xvss $gy 0.29
v12 $xvss $gy
m2 $xvss $gy $xvss $r2bot

# --- pins on metal3
foreach {name x} [list vdd $xvdd vref $xvref vss $xrail] {
    box values [expr {$x - 1.0}] [expr {$sy - 1.0}] [expr {$x + 1.0}] [expr {$sy + 1.0}]
    label $name c metal3
    port make
}
select clear
box values 0 0 0 0
puts "wire_sar_ref: done"
