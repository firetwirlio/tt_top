# Vivado non-project build for the SCU35 (SU35P).
#   vivado -mode batch -source fpga/build.tcl -tclargs <top> <out_dir> <file>...
# Files are read by extension: .xdc constraints, .vhd VHDL-2008, anything else SystemVerilog.
# Writes <out_dir>/<top>.pdi plus timing/utilization reports, and prints @@CHECK lines.
# On Spartan UltraScale+ write_bitstream only writes the parts of a boot image (.bif, PLM,
# .rcdo); bootgen packages them into the .pdi the PMC boot ROM accepts over JTAG. The .bit
# on its own is rejected ("ROM failed to handle config data").
set part xcsu35p-sbvb625-2-e
lassign $argv top out
file mkdir $out

foreach f [lrange $argv 2 end] {
    if {[string match *.xdc $f]} {
        read_xdc $f
    } elseif {[string match *.vhd $f]} {
        read_vhdl -vhdl2008 $f
    } else {
        read_verilog -sv $f
    }
}

synth_design -top $top -part $part
opt_design
place_design
route_design

report_timing_summary -file $out/timing.rpt
report_utilization -file $out/utilization.rpt
report_drc -file $out/drc.rpt
write_bitstream -force $out/$top.bit
exec bootgen -arch spartanup -image $out/$top.bif -w -o $out/$top.pdi

set wns [get_property SLACK [get_timing_paths -max_paths 1 -setup]]
set whs [get_property SLACK [get_timing_paths -max_paths 1 -hold]]
puts "@@CHECK fpga.$top.setup [expr {$wns >= 0 ? "PASS" : "FAIL"}] value=$wns"
puts "@@CHECK fpga.$top.hold [expr {$whs >= 0 ? "PASS" : "FAIL"}] value=$whs"
puts "@@CHECK fpga.$top.image [expr {[file exists $out/$top.pdi] ? "PASS" : "FAIL"}]"
