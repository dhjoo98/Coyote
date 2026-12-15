#!/bin/bash
# Unit test of the CMS window logic (splitter + shim) with mock slaves.
cd "$(dirname "$0")" && mkdir -p xsim_run && cd xsim_run
xvlog -sv ../../../hw/hdl/common/cms/axil_split2.sv ../../../hw/hdl/common/cms/cms_shim.sv ../tb_cms_shim.sv > xvlog.log 2>&1 || { tail -20 xvlog.log; exit 1; }
xelab tb_cms_shim -s sim -timescale 1ns/1ps > xelab.log 2>&1 || { tail -20 xelab.log; exit 1; }
xsim sim -R > xsim.log 2>&1; grep -E "RESULT|FAIL" xsim.log | head -20
