#!/bin/bash
# set PDK to the sky130A folder first
set -e
cd "$(dirname "$0")/.."
: "${PDK:?set PDK to your sky130A folder}"
export PDK CLK_NS=${CLK_NS:-15}
L=$PDK/libs.ref/sky130_fd_sc_hd
O=$PWD/out; mkdir -p out/mg
step() { echo "== $1"; }

step "1 synthesis"
python3 asic/trim_lib.py $L/lib/sky130_fd_sc_hd__tt_025C_1v80.lib asic/dont_use.txt out/syn.lib
sed "s#LIBERTY#../out/syn.lib#g" asic/syn.ys > out/syn.ys
(cd asic && yosys -q -l ../out/syn.log ../out/syn.ys)
if [ -z "$SKIP_PNR" ]; then
step "2 place and route, about 25 minutes"
openroad -exit -no_splash -threads "$(nproc)" asic/pnr.tcl > out/pnr.log 2>&1
fi
step "3 timing"
openroad -exit -no_splash asic/sta.tcl > out/sta.log 2>&1
grep -E '=== corner|MET|VIOLATED' out/sta.log | head -12
step "4 GDSII"
klayout -b -r asic/gds.py -rd pdk=$PDK -rd lefs=$L/techlef/sky130_fd_sc_hd__nom.tlef,$L/lef/sky130_fd_sc_hd.lef,$L/lef/sky130_ef_sc_hd.lef -rd indef=$O/final.def -rd outgds=$O/raw.gds
klayout -b -r asic/patch.py -rd ingds=$O/raw.gds -rd outgds=$O/processor_pipe.gds
step "5 DRC"
klayout -b -r $PDK/libs.tech/klayout/drc/sky130A_mr.drc -rd input=$O/processor_pipe.gds -rd topcell=processor_pipe -rd report=$O/drc.xml -rd feol=true -rd beol=true -rd offgrid=true -rd seal=false -rd floating_met=false -rd thr=2 > out/drc.log 2>&1
python3 asic/drc_count.py out/drc.xml
step "6 LVS"
python3 asic/v2spice.py out/final_pwr.v $L/spice/sky130_fd_sc_hd.spice $L/spice/sky130_ef_sc_hd__decap_12.spice out/sch.spice
(cd out/mg && PDK_ROOT=$(dirname $PDK) GDS=$O/processor_pipe.gds EXT=$O/layout.spice magic -dnull -noconsole -rcfile $PDK/libs.tech/magic/sky130A.magicrc ../../asic/ext.tcl > $O/magic.log 2>&1)
$(command -v netgen-lvs || command -v netgen) -batch lvs "out/layout.spice processor_pipe" "out/sch.spice processor_pipe" $PDK/libs.tech/netgen/sky130A_setup.tcl out/lvs.rpt > out/lvs.log 2>&1
grep Result out/lvs.log
step "7 simulation of the final gates"
iverilog -g2012 -DFUNCTIONAL -DUNIT_DELAY='#0' -s tb_gate -o out/g.vvp asic/tb_gate.v out/final.v $L/verilog/primitives.v $L/verilog/sky130_fd_sc_hd.v 2>/dev/null
vvp -n out/g.vvp | grep -v finish
step "8 pictures"
klayout -z -b -r asic/shot.py -rd gds=$O/processor_pipe.gds -rd out=$O
