#!/usr/bin/env bash
# tb_cpu (directed + 1,300 random programs) on every out-of-order configuration
#   name        FLAG_RENAME ROB FUSE BPRED EARLY MEMDEP LSPIPE
set -e
cd "$(dirname "$0")"
[ -f stress.hex ] || python3 ../tools/gen_stress.py stress.hex 400 1
RTL="../rtl/ALU.v ../rtl/pc.v ../rtl/muldiv.v ../rtl/Controlunit.v ../rtl/Register.v ../rtl/memory.v ../rtl/data_mem.v ../rtl/processor_ooo.v"
CONFIGS="
v3_like     1 8 0 0 0 0 0
no_fuse     1 8 0 3 1 1 1
btfn        1 8 1 0 1 1 1
bimodal     1 8 1 1 1 1 1
gshare      1 8 1 2 1 1 1
no_early    1 8 1 3 0 1 1
no_memdep   1 8 1 3 1 0 1
no_lspipe   1 8 1 3 1 1 0
no_flagren  0 8 1 3 1 1 1
rob4        1 4 1 3 1 1 1
rob16       1 16 1 3 1 1 1
"
run() {
    set -- $1
    iverilog -g2005 -I../tb -DOOO -o m_$1.vvp -DP_FR=$2 -DP_ROB=$3 -DP_FUSE=$4 -DP_BPRED=$5 -DP_EARLY=$6 -DP_MEMDEP=$7 -DP_LSPIPE=$8 $RTL ../tb/tb_cpu.v
    printf "%-12s %s\n" "$1" "$(vvp -n m_$1.vvp | grep 'tb_cpu \[')"
    rm -f m_$1.vvp
}
export -f run; export RTL
echo "$CONFIGS" | grep -v '^$' | xargs -P "$(nproc)" -I{} bash -c 'run "{}"' | tee matrix.log
grep -q FAIL matrix.log && { echo "run_matrix: FAIL"; exit 1; } || echo "run_matrix: all configurations PASS"
