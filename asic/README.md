# Sky130 layout of the pipeline

These scripts take `rtl/processor_pipe.v` to a GDSII file with open source tools.

| Step | Tool | Script |
|---|---|---|
| Synthesis | Yosys | `syn.ys` |
| Placement and routing | OpenROAD | `pnr.tcl` |
| Timing | OpenSTA inside OpenROAD | `sta.tcl` |
| GDSII and DRC | KLayout | `gds.py` and `patch.py` |
| LVS | Magic and Netgen | `ext.tcl` and `v2spice.py` |
| Simulation of the final gates | Icarus Verilog | `tb_gate.v` |

To run it on Linux or WSL

```
export PDK=/path/to/sky130A
./asic/run.sh
```

Placement and routing takes about 25 minutes on two CPU cores. The scripts need the early 2022 OpenROAD build from the litex-hub conda channel. Newer builds may need small command changes in `pnr.tcl`.

The output goes to `out`. The reports and the GDSII file from the finished run are in `results`. KLayout can open the `.gds.gz` file directly.

Close view of 30 um by 30 um without metal 5

![Close view of the layout](../docs/images/pipeline_layout_zoom.png)

## AlphaRoute version

The [alpharoute](alpharoute) folder routes the same placed chip with AlphaRoute in place of the global router of OpenROAD.

## Problems found on the way

* The first run used a 12 ns clock and missed timing at the slow corner by 0.35 ns. The clock was changed to 15 ns.
* Long wires gave antenna violations. Diodes were added on nets longer than 120 um and the count went to 0.
* KLayout reported metal 3 pieces smaller than the minimum area. `patch.py` makes them larger and the DRC is then clean.
