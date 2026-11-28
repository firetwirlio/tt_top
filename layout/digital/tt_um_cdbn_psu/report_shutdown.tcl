# Source inside the loaded post-route OpenSTA session for each signoff corner.
# The caller must load the routed netlist, corner libraries, SPEF and signoff SDC.
# A falling control input forces a falling edge on an active gate.
report_check_types -max_slew -violators -verbose

set problems {}
foreach input {rst_n ena ui_in[4] ui_in[6]} {
    foreach output {uo_out[1] uo_out[2] uo_out[3] uo_out[4]} {
        set start [get_ports $input]
        set stop [get_ports $output]
        if {[llength $start] != 1 || [llength $stop] != 1} {
            lappend problems "$input -> $output: port not uniquely resolved"
            continue
        }
        foreach mode {min max} {
            set args [list -fall_from $start -fall_to $stop -path_delay $mode]
            # The design imposes its 25 ns SDC limit on maximum delay. A minimum
            # report remains useful even where the SDC has no minimum bound.
            if {$mode eq "min"} { lappend args -unconstrained }
            set paths [find_timing_paths {*}$args]
            if {![llength $paths]} {
                lappend problems "$input -> $output ($mode): no timing path"
                continue
            }
            if {$mode eq "max"} {
                foreach path $paths {
                    set slack [get_property $path slack]
                    if {$slack < 0} {
                        lappend problems "$input -> $output: maximum-delay slack $slack"
                    }
                }
            }
            puts "Shutdown $input -> $output ($mode)"
            report_checks {*}$args -fields {slew cap input_pins} -digits 3
        }
    }
}
if {[llength $problems]} {
    error "Shutdown timing failed:\n[join $problems \n]"
}
