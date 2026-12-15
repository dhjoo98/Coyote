#!/bin/bash
# cms_power_read --diag against a mock of the shim window + CMS address map (no FPGA), in four modes:
# ok, nowrite, bit17, gpio, split (the board: 64-bit stores arrive as two beats); see cThread.hpp.
# Usage: run_mock.sh <cms_xcu55.elf>
set -eu
D=$(cd "$(dirname "$0")" && pwd); FW=$(readlink -f "${1:?cms_xcu55.elf}")
T=$(mktemp -d); mkdir -p "$T/coyote"; cp "$D/cThread.hpp" "$T/coyote/"
g++ -std=c++17 -O1 -DCMS_MOCK -I"$T" -o "$T/mock_reader" "$D/../../../examples/cms_power/sw/src/main.cpp" -lboost_program_options
for m in ok nowrite bit17 gpio split; do
    echo "=================== MOCK_MODE=$m"
    MOCK_MODE=$m MOCK_FW="$FW" "$T/mock_reader" --diag --fw "$FW" | grep -E "^diag (T|firmware readback|Micro)"
done
rm -rf "$T"
