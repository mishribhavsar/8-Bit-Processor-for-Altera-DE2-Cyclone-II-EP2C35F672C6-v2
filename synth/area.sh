#!/usr/bin/env bash
# core logic area (instruction ROM and data RAM black-boxed), Lattice ECP5 cells
# usage: area.sh top "param settings" label
top=$1; params=$2; label=$3
R=../rtl
cp=""; [ -n "$params" ] && cp="chparam $params $top;"
yowasp-yosys -q -p "read_verilog bb.v; read_verilog $R/ALU.v $R/pc.v $R/muldiv.v $R/Controlunit.v $R/Register.v $R/processor.v $R/processor_pipe.v $R/processor_ooo.v $R/v3/processor_ooo_v3.v; $cp synth_ecp5 -top $top -noflatten; flatten; tee -q -o stat_$label.txt stat" >/dev/null 2>&1
lut=$(grep -E "^ +[0-9]+ +[0-9.]* *LUT4" stat_$label.txt | awk '{print $1}' | tail -1)
ff=$(grep -E "TRELLIS_FF" stat_$label.txt | awk '{print $1}' | tail -1)
ccu=$(grep -E "CCU2C" stat_$label.txt | awk '{print $1}' | tail -1)
echo "$label,$top,${lut:-0},${ff:-0},${ccu:-0}"
