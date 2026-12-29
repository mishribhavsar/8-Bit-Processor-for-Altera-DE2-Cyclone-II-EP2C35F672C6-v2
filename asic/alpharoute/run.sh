#!/bin/bash
# run asic/run.sh once before this
# PDK is the sky130A folder, AR is the AlphaRoute folder and SETRC is setRC.tcl of sky130hd
set -e
cd "$(dirname "$0")/../.."
: "${PDK:?set PDK}" "${AR:?set AR}" "${SETRC:?set SETRC}"
export PDK CLK_NS=${CLK_NS:-15} AR=$(realpath "$AR")
H=$PWD/asic/alpharoute; N=processor_pipe; SETRC=$(realpath "$SETRC")
[ -d out_openroad ] || mv out out_openroad
rm -rf out; W=$PWD/out/ar; mkdir -p $W/bench/$N $W/tech $W/res
cp out_openroad/pre_route.odb out/

echo "== a export from OpenROAD"
IN=$PWD/out/pre_route.odb OUT=$W openroad -exit -no_splash $H/export.tcl > $W/export.log 2>&1
printf 'read_db out/pre_route.odb\nwrite_def %s\n' $W/bench/$N/$N.def > $W/def.tcl
openroad -exit -no_splash $W/def.tcl > /dev/null
python3 $H/make.py $W out_openroad/route.guide $W/data $N 2> /dev/null

echo "== b AlphaRoute with the slack check"
cp $SETRC $W/tech/setRC.tcl
cp $PDK/libs.ref/sky130_fd_sc_hd/techlef/sky130_fd_sc_hd__nom.tlef $W/tech/tech.tlef
cp $PDK/libs.ref/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__tt_025C_1v80.lib $W/tech/cells.lib
export AR_PDK=sky130 AR_DATA=$W/data AR_OUT=$W/res AR_BENCH=$W/bench AR_TECH=$W/tech AR_CLK_PS=${CLK_NS}000 KEEPCELLS=1 TOL=10 PFX=tm
make -s -C $AR/extension
(cd $AR/extension && python3 -c "import real; real.start_of('$N', -1)" && python3 timed.py -1 10 $N tg) > $W/alpharoute.log 2>&1
python3 $H/guide.py $W out_openroad/route.guide $W/data/$N.net $W/res/tm_${N}_-1_tg_20_cells.pkl out/route.guide

echo "== c detailed routing, about 15 minutes"
IN=$PWD/out/pre_route.odb openroad -exit -no_splash -threads "$(nproc)" $H/droute.tcl > out/pnr.log 2>&1
grep -E 'Number of violations' out/pnr.log | sed -n '1p;$p'
grep -E 'Total (wire length|number of vias) *=' out/pnr.log | tail -2

SKIP_PNR=1 bash asic/run.sh
