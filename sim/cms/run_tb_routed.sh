#!/bin/bash
# tb_cms_ip.sv against the IP as IMPLEMENTED: the cms_subsystem_0 tree taken from a funcsim netlist of the routed
# design (write_verilog -cell .../inst_cms_power -mode funcsim, non-IP modules dropped), RTL splitter + shim.
# Usage: run_tb_routed.sh <cms_ip_routed.v>
set -u
N=$(readlink -f "${1:?routed IP netlist}")
cd "$(dirname "$0")" && mkdir -p xsim_routed && cd xsim_routed
xvlog "$N" "$XILINX_VIVADO/data/verilog/src/glbl.v" > xvlog_ip.log 2>&1 || { grep -E "ERROR" xvlog_ip.log | head; exit 1; }
xvlog -sv ../../../hw/hdl/common/cms/axil_split2.sv ../../../hw/hdl/common/cms/cms_shim.sv ../tb_cms_ip.sv > xvlog_tb.log 2>&1 || { grep ERROR xvlog_tb.log | head; exit 1; }
xelab tb_cms_ip glbl -L unisims_ver -L unimacro_ver -L secureip -L xpm -s sim_routed -timescale 1ns/1ps > xelab.log 2>&1 || { grep -E "ERROR" xelab.log | head; exit 1; }
xsim sim_routed -R > xsim.log 2>&1; grep -E "^(ok|FAIL|info|RESULT|TIMEOUT)" xsim.log
