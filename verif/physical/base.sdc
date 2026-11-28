# Controlled test conditions in ns and pF for the mapped (pre-route) shutdown experiment.
create_clock -name clk -period 20 [get_ports clk]
set_input_transition 0.2 [all_inputs]
set_load $::env(SHUTDOWN_LOAD) [all_outputs]
if {$::env(SHUTDOWN_IO) != 0} {
    foreach input {rst_n ena ui_in[4] ui_in[6]} {
        set_input_delay $::env(SHUTDOWN_IO) -clock clk [get_ports $input]
    }
    set_output_delay $::env(SHUTDOWN_IO) -clock clk [all_outputs]
}
