# Out-of-context place and route of the plant on the SCU35 part: resource use and 50 MHz
# timing (the L-C coupling is a one-clock loop with a multiply in it).
#   vivado -mode batch -source hil/plant_rtl/synth_ooc.tcl -tclargs <out_dir>
set out [lindex $argv 0]
file mkdir $out
read_vhdl -vhdl2008 hil/plant_rtl/buckboost_plant.vhd
synth_design -top buckboost_plant -part xcsu35p-sbvb625-2-e -mode out_of_context
create_clock -name clk -period 20.000 [get_ports clk]
opt_design
place_design
route_design
report_utilization -file $out/utilization.rpt
report_timing_summary -file $out/timing.rpt
set wns [get_property SLACK [get_timing_paths -max_paths 1 -setup]]
set whs [get_property SLACK [get_timing_paths -max_paths 1 -hold]]
puts "@@CHECK hil.plant.setup [expr {$wns >= 0 ? "PASS" : "FAIL"}] value=$wns"
puts "@@CHECK hil.plant.hold [expr {$whs >= 0 ? "PASS" : "FAIL"}] value=$whs"
