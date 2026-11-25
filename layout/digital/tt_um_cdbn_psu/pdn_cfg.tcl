# PDN for tt_um_cdbn_psu with Calvin's SAR macro at (0, 0) (PDN_CFG in config.yaml).
# Based on LibreLane's scripts/openroad/common/pdn_cfg.tcl (Apache-2.0), single-layer branch.
#
# TT analog rule: the power pins are vertical met4 stripes reaching within 10 um of the tile's
# top and bottom; TT connects them on met5 above the tile. So every stripe here is full height.
#   - One VDPWR/VGND pair sits exactly on the SAR's own strips (VPWR met4 x 154-157, VGND met4
#     x 160-163, y 5-209 in layout/lef/sar_adc_wrap.lef). The overlap is the connection; the
#     stripe also feeds the std-cell rails in the strip above the macro (y 211-225.76).
#   - The other pairs cover the digital region x 190-332 at the TT pitch (38.87 um).
# No macro grid is defined, so pdngen adds nothing else over the analog block.
# Offsets are stripe CENTRES, in x from the core area's left edge, which is the die's left edge
# (LEFT_MARGIN_MULT 0). Pair 1: VDPWR centre 155.5 (x 154-157), VGND centre 161.5 (x 160-163).

source $::env(SCRIPTS_DIR)/openroad/common/io.tcl
source $::env(SCRIPTS_DIR)/openroad/common/set_global_connections.tcl
set_global_connections

set_voltage_domain -name CORE -power $::env(VDD_NET) -ground $::env(GND_NET)

define_pdn_grid \
    -name stdcell_grid \
    -starts_with POWER \
    -voltage_domain CORE \
    -pins "met4"

# Pair 1, on the SAR's strips: VDPWR x 154-157, VGND x 160-163 (width 3, 3 um apart).
# Pitch 180 leaves no second copy inside the core (154 + 180 > 332.12).
add_pdn_stripe \
    -grid stdcell_grid \
    -layer met4 \
    -width 3.0 \
    -spacing 3.0 \
    -pitch 180.0 \
    -offset 155.5 \
    -starts_with POWER \
    -extend_to_boundary

# Pairs 2-5, digital region: VDPWR at x 194.0 + n*38.87, VGND 19.435 um to the right of each
# (last VGND ends at x 331.6, inside the core).
add_pdn_stripe \
    -grid stdcell_grid \
    -layer met4 \
    -width 1.6 \
    -spacing 17.835 \
    -pitch 38.87 \
    -offset 194.0 \
    -starts_with POWER \
    -extend_to_boundary

# pdngen cuts pair 1 where it meets u_sar (the macro's met4 pins are obstructions to it, and an
# instance grid can't strap met4 pins with met4), so pair 1 only covers y 209.6-225.76. The
# wrapper below runs pdngen, then replaces those two cut stripes with full-height ones
# (y 0-225.76): the wire and the pin shape. They overlap the SAR's VPWR/VGND strips at the
# same x, which is the connection, and they meet TT's full-height stripe rule.
proc cdbn_full_height {net_name x0 x1} {
    set block [ord::get_db_block]
    set tech [[ord::get_db] getTech]
    set m4 [$tech findLayer met4]
    set die [$block getDieArea]
    set y0 [$die yMin]
    set y1 [$die yMax]
    set net [$block findNet $net_name]
    set done 0
    foreach sw [$net getSWires] {
        foreach box [$sw getWires] {
            if { [$box getTechLayer] == $m4 && [$box xMin] == $x0 && [$box xMax] == $x1 } {
                odb::dbSBox_destroy $box
                if { !$done } {
                    odb::dbSBox_create $sw $m4 $x0 $y0 $x1 $y1 "STRIPE"
                    set done 1
                }
            }
        }
    }
    if { !$done } {
        foreach sw [$net getSWires] {
            foreach box [$sw getWires] {
                set l [$box getTechLayer]
                set ln [expr {$l == "NULL" ? "via" : [$l getName]}]
                puts "  $net_name box $ln [$box xMin] [$box yMin] [$box xMax] [$box yMax]"
            }
        }
        error "cdbn_full_height: no met4 stripe at x $x0-$x1 on $net_name"
    }
    foreach bterm [$net getBTerms] {
        foreach bpin [$bterm getBPins] {
            foreach b [$bpin getBoxes] {
                if { [$b getTechLayer] == $m4 && [$b xMin] == $x0 && [$b xMax] == $x1 } {
                    odb::dbBPin_destroy $bpin
                    set nbp [odb::dbBPin_create $bterm]
                    odb::dbBox_create $nbp $m4 $x0 $y0 $x1 $y1
                    $nbp setPlacementStatus FIRM
                    break
                }
            }
        }
    }
    puts "\[INFO CDBN\] $net_name met4 stripe x [expr {$x0 / 1000.0}]-[expr {$x1 / 1000.0}] now spans the die height"
}

if { [info commands cdbn_pdngen_orig] == "" } {
    rename pdngen cdbn_pdngen_orig
    proc pdngen {args} {
        cdbn_pdngen_orig {*}$args
        cdbn_full_height $::env(VDD_NET) 154000 157000
        cdbn_full_height $::env(GND_NET) 160000 163000
    }
}

# Std-cell rails on met1, tied to the met4 stripes.
add_pdn_stripe \
    -grid stdcell_grid \
    -layer met1 \
    -width $::env(PDN_RAIL_WIDTH) \
    -followpins

add_pdn_connect \
    -grid stdcell_grid \
    -layers "met1 met4"
