# Timing constraints for tt_um_cdbn_psu (PNR_SDC_FILE and SIGNOFF_SDC_FILE in config.yaml).
# LibreLane's base constraints first: the clock, input/output delays, driving cells.
source $::env(SCRIPTS_DIR)/base.sdc

# Asynchronous forced-off paths. ena, rst_n, ui[4] (ocp_n) and ui[6] (hw_kill_n) force the gate
# pins uo[4:1] low through combinational logic, with no clock edge (REQ-gate_safety-01..04,
# REQ-core_top-04). They are not clocked paths, so the base file's clocked input/output delays
# don't describe them. They still need a bound: the forced-off must reach the pins quickly.
# 25 ns is well inside any switching period (5 us) and far below the watchdog (5.4 us).
set_max_delay 25 \
    -from [get_ports {rst_n ena ui_in[4] ui_in[6]}] \
    -to [get_ports {uo_out[1] uo_out[2] uo_out[3] uo_out[4]}]
