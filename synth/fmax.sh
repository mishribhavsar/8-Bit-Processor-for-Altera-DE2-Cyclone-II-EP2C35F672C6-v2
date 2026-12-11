#!/usr/bin/env bash
# place and route one core (with its instruction ROM and data RAM) on a Lattice
# ECP5-45F (speed 6) and report the register-to-register Fmax
# usage: fmax.sh top "param settings" label [seed]
top=$1; params=$2; label=$3; seed=${4:-1}
R=../rtl
cp=""; [ -n "$params" ] && cp="chparam $params $top;"
yowasp-yosys -q -p "read_verilog $R/ALU.v $R/pc.v $R/muldiv.v $R/Controlunit.v $R/Register.v $R/memory.v $R/data_mem.v $R/processor.v $R/processor_pipe.v $R/processor_ooo.v $R/v1/processor_ooo_v1.v; $cp synth_ecp5 -top $top -json ${label}_s$seed.json" >/dev/null 2>&1
yowasp-nextpnr-ecp5 --45k --package CABGA381 --speed 6 --freq 100 --json ${label}_s$seed.json --lpf-allow-unconstrained --seed $seed --log pnr_${label}_s$seed.log >/dev/null 2>&1
f=$(grep "Max frequency for clock" pnr_${label}_s$seed.log | tail -1 | sed -E 's/.*: ([0-9.]+) MHz.*/\1/')
echo "$label,$top,$seed,${f:-NA}"
rm -f ${label}_s$seed.json
