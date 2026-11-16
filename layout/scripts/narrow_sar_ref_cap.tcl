# narrow_sar_ref_cap.tcl - make the reference decap C1 in sar_ref a narrow
# column (cap_mim_m3_1, W=14 L=30, 1 x 6, about 5 pF) so the clock block fits
# beside the SAR core. The cap keeps its right edge and bottom edge, and the
# pins (vdd, vref, vss) stay where they were.
# Needs sar_ref as left by swap_sar_ref_cap.tcl (30 x 30 cap_mim_m3_1).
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

select cell C1
lassign [box values] ox1 oy1 ox2 oy2
# 31.86 wide from PDK 1.0.493, 32.16 from newer PDKs (stack option on)
if {abs(($ox2 - $ox1) - 31.86) > 0.05 && abs(($ox2 - $ox1) - 32.16) > 0.05} {
    select clear
    error "narrow_sar_ref_cap: C1 is not the 30 x 30 cap_mim_m3_1 (run swap_sar_ref_cap.tcl first, or it was already narrowed)"
}
# pin stack positions (as placed by wire_sar_ref.tcl), from the left/bottom edges
set sy    [expr {$oy1 - 6.2}]
set xvref [expr {$ox1 + 14.585}]
set xvss  [expr {$ox1 + 31.985}]
set ox2   [expr {$ox1 + 31.86}]
delete
select clear

# remove the old metal4 wiring (stack tops and jogs)
box values [expr {$ox1 - 5}] [expr {$sy - 5}] [expr {$ox2 + 5}] [expr {$oy2 + 5}]
erase metal4
erase via3

# new narrow cap: same right edge, same bottom edge
set nw 15.86
box values $ox2 $oy1 $ox2 $oy1
magic::gencell sky130::sky130_fd_pr__cap_mim_m3_1 C1 w 14 l 30 nx 1 ny 6 bconnect 1 tconnect 1 stack 0 doports 0
select cell C1
move to [expr {$ox2 - $nw}] $oy1
set nb [box values]
select clear
set ncx  [expr {$ox2 - $nw / 2.0}]
set nbot [lindex $nb 1]
set xt [expr {$ncx - 0.73}]      ;# top-plate metal4 centre strip
set xb [expr {$ox2 - 0.26}]      ;# bottom-plate metal4 rail

# stacks back up to metal4, then metal4 jogs into the cap (vref jog lower than vss jog)
foreach {xs xc dj} [list $xvref $xt 2.4 $xvss $xb 1.2] {
    sq metal4 $xs $sy 2.4
    sq via3   $xs $sy 1.6
    set yj [expr {$nbot - $dj}]
    rect metal4 [expr {$xs - 0.3}] $sy [expr {$xs + 0.3}] $yj
    rect metal4 [expr {min($xs,$xc) - 0.3}] [expr {$yj - 0.3}] [expr {max($xs,$xc) + 0.3}] [expr {$yj + 0.3}]
    rect metal4 [expr {$xc - 0.26}] [expr {$yj - 0.3}] [expr {$xc + 0.26}] [expr {$nbot + 0.6}]
}
box values 0 0 0 0
puts "narrow_sar_ref_cap: done (new C1 at $nb)"
