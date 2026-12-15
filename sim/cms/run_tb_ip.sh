#!/bin/bash
# cms_shim + the real cms_subsystem_0 gate-level netlists from a built EN_CMS shell.
# Usage: run_tb_ip.sh <build dir>   (e.g. ~/dhjoo/Ryloth/direct_hbm/cms16w/build)
set -u
B=${1:?build dir}
G=$(find "$B" -type d -path "*ip/cms_subsystem_0" | grep "\.gen/" | head -1)
[ -n "$G" ] || { echo "no cms_subsystem_0 under $B"; exit 1; }
cd "$(dirname "$0")" && mkdir -p xsim_ip && cd xsim_ip
ls "$G"/bd_0/ip/ip_*/*_sim_netlist.v > netlists.f
# the top netlist holds empty stubs for its sub-IPs; point it at the real sub-IP netlists
python3 ../fix_top_netlist.py "$G"/cms_subsystem_0_sim_netlist.v cms_top_fixed.v $(cat netlists.f) || exit 1
echo cms_top_fixed.v >> netlists.f
xvlog -f netlists.f "$XILINX_VIVADO/data/verilog/src/glbl.v" > xvlog_ip.log 2>&1 || { grep -E "ERROR" xvlog_ip.log | head; exit 1; }
xvlog -sv ../../../hw/hdl/common/cms/axil_split2.sv ../../../hw/hdl/common/cms/cms_shim.sv ../tb_cms_ip.sv > xvlog_tb.log 2>&1 || { grep ERROR xvlog_tb.log | head; exit 1; }
xelab tb_cms_ip glbl -L unisims_ver -L unimacro_ver -L secureip -L xpm -s sim_ip -timescale 1ns/1ps > xelab.log 2>&1 || { grep -E "ERROR" xelab.log | head; exit 1; }
xsim sim_ip -R > xsim.log 2>&1; grep -E "^(ok|FAIL|info|RESULT|TIMEOUT)| (AR|R |AW|W |B ) " xsim.log
