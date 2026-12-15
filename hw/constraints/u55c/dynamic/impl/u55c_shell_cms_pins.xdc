# Satellite controller (MSP432) UART and GPIO for the card-management subsystem (EN_CMS builds).
# Pins as in AMD's U55C XRT shell (hw_bb_locked.dcp of xilinx_u55c_gen3x16_xdma_3_202210_1): the CMS
# axi_uartlite_satellite drives io_uart_satellite_ctrl_00_txd on BH42 and reads io_uart_satellite_ctrl_00_rxd on BJ42
# (bank 65, LVCMOS18, DRIVE 4, SLOW); io_data_satellite_ctrl_00[0..3] = MSP_GPIO0-3 on BE46 BH46 BF45 BF46.
# Not the board file's FPGA_TXD_MSP / FPGA_RXD_MSP (BH12 / BH14, bank 68): cms16w (11/25) used those, and the CMS
# firmware never heard the satellite controller (STATUS sc_mode 0). Buffers live in the shell (the IOBs sit inside
# its pblock), as for fpga_burn; this file is re-applied by every shell build.
set_property PACKAGE_PIN BH42 [get_ports -quiet msp_uart_txd]
set_property PACKAGE_PIN BJ42 [get_ports -quiet msp_uart_rxd]
set_property PACKAGE_PIN BE46 [get_ports -quiet {msp_gpio[0]}]
set_property PACKAGE_PIN BH46 [get_ports -quiet {msp_gpio[1]}]
set_property PACKAGE_PIN BF45 [get_ports -quiet {msp_gpio[2]}]
set_property PACKAGE_PIN BF46 [get_ports -quiet {msp_gpio[3]}]
set_property IOSTANDARD LVCMOS18 [get_ports -quiet {msp_uart_txd msp_uart_rxd msp_gpio[*]}]
set_property DRIVE 4 [get_ports -quiet msp_uart_txd]
set_property SLEW SLOW [get_ports -quiet msp_uart_txd]
set_false_path -to [get_ports -quiet msp_uart_txd]
set_false_path -from [get_ports -quiet {msp_uart_rxd msp_gpio[*]}]
