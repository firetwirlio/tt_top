# SCU35 USB-UART pins (FT4232H ports B/C/D). Locations and standards from the Xilinx scu35
# 1.0 board files (part0_pins.xml); rxd is the FPGA input. Used with scu35_bringup.xdc.
set_property -dict {PACKAGE_PIN AC6 IOSTANDARD LVCMOS33} [get_ports {uart_rxd[0]}]
set_property -dict {PACKAGE_PIN AB6 IOSTANDARD LVCMOS33} [get_ports {uart_txd[0]}]
set_property -dict {PACKAGE_PIN AB4 IOSTANDARD LVCMOS33} [get_ports {uart_rxd[1]}]
set_property -dict {PACKAGE_PIN AB5 IOSTANDARD LVCMOS33} [get_ports {uart_txd[1]}]
set_property -dict {PACKAGE_PIN AD4 IOSTANDARD LVCMOS33} [get_ports {uart_rxd[2]}]
set_property -dict {PACKAGE_PIN AC4 IOSTANDARD LVCMOS33} [get_ports {uart_txd[2]}]

# Asynchronous serial lines: rxd goes through a 2-FF synchronizer, txd is a registered bit
# sampled by the bridge chip at 1 Mbaud. No clock-relative timing applies.
set_false_path -from [get_ports {uart_rxd[*]}]
set_false_path -to [get_ports {uart_txd[*]}]
