# build_sar_mux.tcl - draw the 2:1 input mux (cell sar_mux) from scratch.
# Run in Magic with an EMPTY cell sar_mux loaded:   source layout/scripts/build_sar_mux.tcl
# Devices (from analog/xschem/sar/sar_mux.sch), all L = 0.15:
#   M1 nfet W2  in_vout-out, gate selb     M2 pfet W4  in_vout-out, gate sel
#   M5 nfet W2  in_iout-out, gate sel      M3 pfet W4  in_iout-out, gate selb
#   M6 nfet W2  selb-vss,   gate sel       M4 pfet W4  selb-vdd,   gate sel
# Layout: nfet row at y=0, pfet row (flipped, gates facing down) at y=6.6.
# Horizontal nets on metal2 tracks, vertical drops on metal1.
# Pins (metal2): in_vout, in_iout, out, sel, vdd, vss.

units microns
snap internal

proc rect {layer x1 y1 x2 y2} {
    box values $x1 $y1 $x2 $y2
    paint $layer
}
proc sq {layer x y w h} {
    rect $layer [expr {$x - $w/2.0}] [expr {$y - $h/2.0}] [expr {$x + $w/2.0}] [expr {$y + $h/2.0}]
}
# via1 with metal1/metal2 pads at x,y
proc v12 {x y} {
    sq metal1 $x $y 0.26 0.32
    sq metal2 $x $y 0.26 0.32
    sq via1   $x $y 0.26 0.26
}
# vertical metal1 wire at x from y1 to y2, width w
proc vm1 {x y1 y2 {w 0.23}} {
    rect metal1 [expr {$x - $w/2.0}] [expr {min($y1,$y2)}] [expr {$x + $w/2.0}] [expr {max($y1,$y2)}]
}
# horizontal metal2 track at y from x1 to x2 (0.2 overhang each end)
proc hm2 {y x1 x2} {
    rect metal2 [expr {min($x1,$x2) - 0.2}] [expr {$y - 0.15}] [expr {max($x1,$x2) + 0.2}] [expr {$y + 0.15}]
}
# tap contact (local interconnect -> metal1) at x,y
proc tap {x y} {
    sq mcon   $x $y 0.17 0.17
    sq metal1 $x $y 0.23 0.29
}
# place instance so its centre is at x,y
proc place {inst x y} {
    select cell $inst
    set b [box values]
    set hx [expr {([lindex $b 2] - [lindex $b 0]) / 2.0}]
    set hy [expr {([lindex $b 3] - [lindex $b 1]) / 2.0}]
    move to [expr {$x - $hx}] [expr {$y - $hy}]
    select clear
}
proc centre {inst} {
    select cell $inst
    set b [box values]
    select clear
    return [list [expr {([lindex $b 0] + [lindex $b 2]) / 2.0}] \
                 [expr {([lindex $b 1] + [lindex $b 3]) / 2.0}]]
}

# ---- devices
set n sky130::sky130_fd_pr__nfet_01v8
set p sky130::sky130_fd_pr__pfet_01v8
set yN 0.0
set yP 6.6
foreach {name x} {M1 0 M5 4 M6 8} {
    box values [expr {$x - 1}] -1 [expr {$x + 1}] 1
    magic::gencell $n $name w 2 l 0.15 nf 1 botc 0 topc 1
    place $name $x $yN
}
foreach {name x} {M2 1 M3 5 M4 9} {
    box values [expr {$x - 1}] [expr {$yP - 1}] [expr {$x + 1}] [expr {$yP + 1}]
    magic::gencell $p $name w 4 l 0.15 nf 1 botc 0 topc 1
    select cell $name
    upsidedown
    select clear
    place $name $x $yP
}
foreach i {M1 M5 M6 M2 M3 M4} { lassign [centre $i] X($i) Y($i) }

# ---- geometry offsets (generator: nfet W2 / pfet W4, L 0.15, gate contact on one side)
set sd   0.22    ;# source/drain metal1 stripe centre, +-x from device centre
set ng   1.12    ;# nfet gate pad, +y
set nbot -1.155  ;# nfet stripe bottom end
set nbk  -1.63   ;# nfet guard ring bottom bar
set pg   -2.14   ;# pfet gate pad after flip
set ptop 2.18    ;# pfet stripe top end after flip
set pbk  2.655   ;# pfet guard ring top bar after flip
set bk   0.65    ;# tap x offset

# metal2 track y positions (nfet row at 0, pfet row at 6.6)
set t(nin_vout) -2.4; set t(nout) -3.2; set t(nin_iout) -4.0; set t(nselb) -4.8; set t(vss) -5.6
set t(selb) 2.4; set t(sel) 3.2
set t(pin_vout) 10.0; set t(pout) 10.8; set t(pin_iout) 11.6; set t(pselb) 12.4; set t(vdd) 13.2
# columns joining bottom and top tracks
set c(in_vout) [expr {$X(M4) + 2.0}]
set c(out)     [expr {$X(M4) + 3.0}]
set c(in_iout) [expr {$X(M4) + 4.0}]
set c(selb)    [expr {$X(M4) + 5.0}]
set xpin [expr {$X(M4) + 6.0}]
set xl   [expr {$X(M1) - 1.2}]

# ---- nfet drops: terminal -> track
proc ndrop {inst side tr} {
    global X Y sd nbot
    set x [expr {$X($inst) + $side * $sd}]
    vm1 $x [expr {$Y($inst) + $nbot + 0.06}] $tr
    v12 $x $tr
    return $x
}
proc pdrop {inst side tr} {
    global X Y sd ptop
    set x [expr {$X($inst) + $side * $sd}]
    vm1 $x [expr {$Y($inst) + $ptop - 0.06}] $tr
    v12 $x $tr
    return $x
}
proc ntap {inst tr} {
    global X Y bk nbk
    set x [expr {$X($inst) + $bk}]
    set y [expr {$Y($inst) + $nbk}]
    tap $x $y
    vm1 $x $y $tr
    v12 $x $tr
    return $x
}
proc ptap {inst tr} {
    global X Y bk pbk
    set x [expr {$X($inst) + $bk}]
    set y [expr {$Y($inst) + $pbk}]
    tap $x $y
    vm1 $x $y $tr
    v12 $x $tr
    return $x
}
proc gate {inst off tr} {
    global X Y
    set x $X($inst)
    vm1 $x [expr {$Y($inst) + $off}] $tr 0.26
    v12 $x $tr
    return $x
}

# bottom (nfet) side
set a [ndrop M1 -1 $t(nin_vout)];                    hm2 $t(nin_vout) $a $c(in_vout); v12 $c(in_vout) $t(nin_vout)
set a [ndrop M1  1 $t(nout)]; ndrop M5 1 $t(nout);   hm2 $t(nout) $a $c(out);         v12 $c(out) $t(nout)
set a [ndrop M5 -1 $t(nin_iout)];                    hm2 $t(nin_iout) $a $c(in_iout); v12 $c(in_iout) $t(nin_iout)
set a [ndrop M6 -1 $t(nselb)];                       hm2 $t(nselb) $a $c(selb);       v12 $c(selb) $t(nselb)
ndrop M6 1 $t(vss)
foreach i {M1 M5 M6} { ntap $i $t(vss) }
hm2 $t(vss) $xl [expr {$X(M6) + $bk}]

# top (pfet) side
set a [pdrop M2 -1 $t(pin_vout)];                    hm2 $t(pin_vout) $a $c(in_vout); v12 $c(in_vout) $t(pin_vout)
set a [pdrop M2  1 $t(pout)]; pdrop M3 1 $t(pout);   hm2 $t(pout) $a $c(out);         v12 $c(out) $t(pout)
set a [pdrop M3 -1 $t(pin_iout)];                    hm2 $t(pin_iout) $a $c(in_iout); v12 $c(in_iout) $t(pin_iout)
set a [pdrop M4  1 $t(pselb)];                       hm2 $t(pselb) $a $c(selb);       v12 $c(selb) $t(pselb)
pdrop M4 -1 $t(vdd)
foreach i {M2 M3 M4} { ptap $i $t(vdd) }
hm2 $t(vdd) $xl [expr {$X(M4) + $bk}]

# middle: gates
gate M1 $ng $t(selb); gate M3 $pg $t(selb)
gate M5 $ng $t(sel);  gate M6 $ng $t(sel); gate M2 $pg $t(sel); gate M4 $pg $t(sel)
hm2 $t(selb) $X(M1) $c(selb); v12 $c(selb) $t(selb)
hm2 $t(sel)  $X(M2) $xpin

# columns (metal1) joining the bottom and top tracks
vm1 $c(in_vout) $t(nin_vout) $t(pin_vout)
vm1 $c(out)     $t(nout)     $t(pout)
vm1 $c(in_iout) $t(nin_iout) $t(pin_iout)
vm1 $c(selb)    $t(nselb)    $t(pselb)

# ---- pins on metal2
proc pin {name x y} {
    box values [expr {$x - 0.13}] [expr {$y - 0.15}] [expr {$x + 0.13}] [expr {$y + 0.15}]
    label $name c metal2
    port make
}
pin in_vout $c(in_vout) $t(nin_vout)
pin out     $c(out)     $t(nout)
pin in_iout $c(in_iout) $t(nin_iout)
pin sel     $xpin       $t(sel)
pin vss     $xl         $t(vss)
pin vdd     $xl         $t(vdd)
select clear
box values 0 0 0 0
puts "build_sar_mux: done"
