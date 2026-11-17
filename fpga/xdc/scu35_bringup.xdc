# SCU35 bring-up pins. Locations and standards from the Xilinx scu35 1.0 board files
# (part0_pins.xml); sysclk frequency from board.xml (sys_diff_clock, 100 MHz).
set_property -dict {PACKAGE_PIN F23 IOSTANDARD LVDS} [get_ports sysclk_p]
set_property -dict {PACKAGE_PIN E23 IOSTANDARD LVDS} [get_ports sysclk_n]
create_clock -name sysclk -period 10.000 [get_ports sysclk_p]

set_property -dict {PACKAGE_PIN W22  IOSTANDARD LVCMOS33} [get_ports led0_r]
set_property -dict {PACKAGE_PIN AB18 IOSTANDARD LVCMOS33} [get_ports led0_g]
set_property -dict {PACKAGE_PIN AA18 IOSTANDARD LVCMOS33} [get_ports led0_b]
set_property -dict {PACKAGE_PIN V18  IOSTANDARD LVCMOS33} [get_ports led1_r]
set_property -dict {PACKAGE_PIN V17  IOSTANDARD LVCMOS33} [get_ports led1_g]
set_property -dict {PACKAGE_PIN Y20  IOSTANDARD LVCMOS33} [get_ports led1_b]

# LEDs are static indicators: no timing requirement on the outputs.
set_false_path -to [get_ports {led*}]
