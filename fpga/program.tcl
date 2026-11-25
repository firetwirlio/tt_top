# Program the SCU35 over JTAG and confirm configuration.
#   vivado -mode batch -source fpga/program.tcl -tclargs <image.pdi>
# Prints @@CHECK lines for the JTAG target and the DONE bit.
set image [lindex $argv 0]
open_hw_manager
connect_hw_server -allow_non_jtag
set targets [get_hw_targets -quiet]
puts "@@CHECK fpga.program.target [expr {[llength $targets] == 1 ? "PASS" : "FAIL"}] value=[llength $targets]"
if {[llength $targets] != 1} {
    error "expected one JTAG target, found: $targets"
}
open_hw_target [lindex $targets 0]
set dev [lindex [get_hw_devices xcsu35p*] 0]
current_hw_device $dev
set_property PROGRAM.FILE $image $dev
program_hw_devices $dev
refresh_hw_device $dev

set done [get_property {REGISTER.JTAG_STATUS.BIT[34]_DONE} $dev]
puts "@@CHECK fpga.program.done [expr {$done == 1 ? "PASS" : "FAIL"}] value=$done"
puts "BOOT_MODE=[get_property {REGISTER.JTAG_STATUS.BIT[14:12]_BOOT_MODE} $dev]"
puts "JTAG_STATUS=[get_property REGISTER.JTAG_STATUS $dev]"
puts "ERROR_STATUS=[get_property REGISTER.ERROR_STATUS $dev]"
close_hw_target
