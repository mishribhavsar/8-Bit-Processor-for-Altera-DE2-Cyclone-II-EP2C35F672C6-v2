#!/usr/bin/env bash
# Benchmarks on every out-of-order configuration, writes sim/bench.csv
#   name        FLAG_RENAME ROB FUSE BPRED EARLY MEMDEP LSPIPE   (v1 = the v1 core, rtl/v1)
set -e
cd "$(dirname "$0")"
RTL="../rtl/ALU.v ../rtl/pc.v ../rtl/muldiv.v ../rtl/Controlunit.v ../rtl/Register.v ../rtl/memory.v ../rtl/data_mem.v ../rtl/processor.v ../rtl/processor_pipe.v ../rtl/processor_ooo.v"
CONFIGS="
v1          - - - - - - -
v1_like       1 8 0 0 0 0 0
full          1 8 1 3 1 1 1
no_fuse       1 8 0 3 1 1 1
btfn          1 8 1 0 1 1 1
bimodal       1 8 1 1 1 1 1
gshare        1 8 1 2 1 1 1
no_early      1 8 1 3 0 1 1
no_memdep     1 8 1 3 1 0 1
no_lspipe     1 8 1 3 1 1 0
no_flagren    0 8 1 3 1 1 1
no_flagren_v1 0 8 0 0 0 0 0
rob4          1 4 1 3 1 1 1
rob16         1 16 1 3 1 1 1
rob32         1 32 1 3 1 1 1
"
echo "config,bench,n,instr,cyc_single,cyc_pipe,cyc_ooo,td_retiring,td_badspec,td_frontend,td_be_mem,td_be_md,td_be_core,branches,mispredicts,fused,fwd_loads,error" > bench.csv
echo "$CONFIGS" | while read name fr rob fuse bp early md lsp; do
    [ -z "$name" ] && continue
    if [ "$name" = v1 ]; then
        iverilog -g2005 -I../tb -o tb_bench_$name.vvp -DCFG=\"v1\" -DV1 $RTL ../rtl/v1/processor_ooo_v1.v ../tb/tb_bench.v
    else
    iverilog -g2005 -I../tb -o tb_bench_$name.vvp -DCFG=\"$name\" -DP_FR=$fr -DP_ROB=$rob -DP_FUSE=$fuse \
        -DP_BPRED=$bp -DP_EARLY=$early -DP_MEMDEP=$md -DP_LSPIPE=$lsp $RTL ../tb/tb_bench.v
    fi
    vvp -n tb_bench_$name.vvp | grep -v finish
    rm -f tb_bench_$name.vvp
done
grep -q ",1$" bench.csv && { echo "run_bench: FAIL"; exit 1; } || echo "run_bench: all configurations PASS"
