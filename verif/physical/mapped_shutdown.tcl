# OpenSTA experiment for the synthesized top. The release flow loads routed parasitics separately.
if {[catch {
    read_liberty $::env(SHUTDOWN_LIB)
    read_verilog $::env(SHUTDOWN_NETLIST)
    link_design tt_um_cdbn_psu
    source layout/digital/tt_um_cdbn_psu/tt_um_cdbn_psu.sdc
    if {$::env(SHUTDOWN_NEGATIVE)} {
        set_max_delay 0.1 -from [get_ports {rst_n ena ui_in[4] ui_in[6]}] \
                          -to [get_ports {uo_out[1] uo_out[2] uo_out[3] uo_out[4]}]
    }
    source layout/digital/tt_um_cdbn_psu/report_shutdown.tcl
} message]} {
    puts stderr $message
    exit 1
}
