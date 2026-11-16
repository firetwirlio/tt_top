# swap_sar_ref_cap.tcl - replace the reference decap C1 in sar_ref with
# sky130_fd_pr__cap_mim_m3_1 (metal3/metal4 plates). Tiny Tapeout forbids
# metal5, which the old cap_mim_m3_2 used. Same size and value:
# 30 x 30 um, 1 x 6 array, about 10.9 pF. The pins (vdd, vref, vss) stay where
# they were, so nothing in sar_adc_wrap has to move.
# Run in the Magic console with sar_ref loaded, then: writeall force

units microns
snap internal

proc rect {layer x1 y1 x2 y2} {
    box values $x1 $y1 $x2 $y2
    paint $layer
}
proc sq {layer x y s} {
    set h [expr {$s / 2.0}]
    rect $layer [expr {$x - $h}] [expr {$y - $h}] [expr {$x + $h}] [expr {$y + $h}]
}

# old cap position (pins were placed relative to it by wire_sar_ref.tcl)
select cell C1
set ob [box values]
lassign $ob ox1 oy1 ox2 oy2
set cx [expr {($ox1 + $ox2) / 2.0}]
set cy [expr {($oy1 + $oy2) / 2.0}]
set sy    [expr {$oy1 - 5.0}]
set xvref [expr {$cx - 1.345}]
set xvss  [expr {$ox2 - 0.745}]
delete
select clear

# remove the metal4/metal5 part of the old wiring (stack tops and strips)
box values [expr {$ox1 - 5}] [expr {$sy - 5}] [expr {$ox2 + 5}] [expr {$oy2 + 5}]
erase metal5
erase via4
erase metal4
erase via3

# new cap, centred where the old one was
box values $cx $cy $cx $cy
magic::gencell sky130::sky130_fd_pr__cap_mim_m3_1 C1 w 30 l 30 nx 1 ny 6 bconnect 1 tconnect 1 stack 0 doports 0
select cell C1
move to [expr {$cx - 15.93}] [expr {$cy - 94.8}]
set nb [box values]
select clear
set nbot [lindex $nb 1]
# top-plate metal4 centre strip and bottom-plate metal4 rail (generator geometry)
set xt [expr {$cx - 0.73}]
set xb [expr {$cx + 15.67}]

# stacks back up to metal4, then short metal4 jogs into the cap
foreach {xs xc} [list $xvref $xt $xvss $xb] {
    sq metal4 $xs $sy 2.4
    sq via3   $xs $sy 1.6
    set yj [expr {$nbot - 2.4}]
    rect metal4 [expr {$xs - 0.3}] $sy [expr {$xs + 0.3}] $yj
    rect metal4 [expr {min($xs,$xc) - 0.3}] [expr {$yj - 0.3}] [expr {max($xs,$xc) + 0.3}] [expr {$yj + 0.3}]
    rect metal4 [expr {$xc - 0.26}] [expr {$yj - 0.3}] [expr {$xc + 0.26}] [expr {$nbot + 0.6}]
}
box values 0 0 0 0
puts "swap_sar_ref_cap: done (new C1 at $nb)"
