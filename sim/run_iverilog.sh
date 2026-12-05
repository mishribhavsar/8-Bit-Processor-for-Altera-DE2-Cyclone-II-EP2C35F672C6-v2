#!/usr/bin/env bash
# All self-checking testbenches with Icarus Verilog. Exits non-zero on any failure.
#   ./run_iverilog.sh          unit tests, three cores, benchmarks, board wrapper
#   ./run_iverilog.sh --all    also every out-of-order configuration (run_matrix.sh)
set -e
cd "$(dirname "$0")"
RTL="../rtl/ALU.v ../rtl/pc.v ../rtl/muldiv.v ../rtl/Controlunit.v ../rtl/Register.v ../rtl/memory.v ../rtl/data_mem.v ../rtl/processor.v ../rtl/processor_pipe.v ../rtl/processor_ooo.v"
IV="iverilog -g2005 -I../tb"
python3 ../tools/gen_stress.py stress.hex 400 1
LOG=run.log; : > $LOG
t() { "$@" | tee -a $LOG; }

$IV -o tb_alu.vvp ../rtl/ALU.v ../tb/tb_alu.v                && t vvp -n tb_alu.vvp
$IV -o tb_muldiv.vvp ../rtl/muldiv.v ../tb/tb_muldiv.v       && t vvp -n tb_muldiv.vvp
$IV -o tb_cpu_single.vvp       $RTL ../tb/tb_cpu.v           && t vvp -n tb_cpu_single.vvp
$IV -o tb_cpu_pipe.vvp   -DPIPE $RTL ../tb/tb_cpu.v          && t vvp -n tb_cpu_pipe.vvp
$IV -o tb_cpu_ooo.vvp    -DOOO  $RTL ../tb/tb_cpu.v          && t vvp -n tb_cpu_ooo.vvp
$IV -o tb_de2_top.vvp $RTL ../board/seg7_hex.v ../board/de2_top.v ../tb/tb_de2_top.v && t vvp -n tb_de2_top.vvp
rm -f *.vvp
t ./run_bench.sh
[ "$1" = "--all" ] && t ./run_matrix.sh
if grep -qE "FAIL|ERROR" $LOG; then echo "REGRESSION FAILED"; exit 1; fi
echo "ALL TESTS PASS"
