# Global routing with AlphaRoute

This folder takes the placed chip from `asic/run.sh` and does the global routing of the signal nets with [AlphaRoute](https://github.com/mishribhavsar/AlphaRoute_Extended_Version). The rest of the flow is the same as the OpenROAD version.

## What AlphaRoute does here

1. `export.tcl` reads the placed chip and writes the free tracks and the pin positions and the slack of every pin.
2. `make.py` turns these into the `.cap` and `.net` files that AlphaRoute reads.
3. AlphaRoute routes all 8,260 signal nets once and then runs 10 passes. Each pass takes the worst 20% of the congested nets and reroutes only their congested connections.
4. After each reroute the Elmore delay to every pin is compared with its slack. The net goes back to its old route if a pin goes over.
5. `guide.py` writes the routes as a guide file. The 1,277 clock nets keep the routes of OpenROAD.
6. `droute.tcl` gives the guide file to the detailed router of OpenROAD. Timing, DRC, LVS and the gate simulation then run from `asic/run.sh`.

The LLM tuning of AlphaRoute is not used here so that every run gives the same routes.

## Results

| | OpenROAD | AlphaRoute |
|---|---|---|
| Violations after the first detailed routing pass | 15,087 | 9,358 |
| Violations at the end | 0 | 0 |
| Wire length | 344,909 µm | 340,431 µm |
| Vias | 81,931 | 80,279 |
| Metal 1 | 144,161 µm | 127,518 µm |
| Metal 2 | 159,410 µm | 147,634 µm |
| Metal 3 | 34,682 µm | 47,754 µm |
| Metal 4 | 6,443 µm | 16,386 µm |
| Metal 5 | 0 µm | 967 µm |
| Setup slack tt / ss / ff | 7.22 / 0.35 / 8.03 ns | 7.23 / 0.34 / 8.04 ns |
| Hold slack tt / ss / ff | 0.29 / 0.55 / 0.15 ns | 0.30 / 0.55 / 0.16 ns |

DRC and antenna violations are 0 and LVS matches in both. The final gates of the AlphaRoute version give the correct sum on all 12 inputs.

The slack check did not have to put any route back. The tightest slack before routing was 3.18 ns and the wire delays are much smaller than that.

## Limits

* This is one chip with one placement so it does not show that AlphaRoute gives shorter wires in general.
* At 60% utilization and a 12 ns clock AlphaRoute could not finish the chip and left 53 violations. It charges a full track for every via and plans too many wires in dense areas. The OpenROAD run was stopped after 14 passes and was not clean either.
* The OpenROAD build is from early 2022 and a newer one may do better.

## Changes to AlphaRoute for Sky130

AlphaRoute was written for the NanGate45 designs of the ISPD 2025 contest. `sky130.patch` has the changes that it needs for this chip.

* The layer names, units and parasitics of Sky130
* The edge cost is scaled by the number of tracks on each layer because Sky130 has 20 on metal 1 and only 2 on metal 5
* The DEF reader accepts the files that OpenROAD writes

The Sky130 settings are used only when `AR_PDK` is set to `sky130`.

## Running it

Run `asic/run.sh` first. The patch is for commit `ad70eaf` of AlphaRoute.

```
git clone https://github.com/mishribhavsar/AlphaRoute_Extended_Version
cd AlphaRoute_Extended_Version
git checkout ad70eaf
git apply /path/to/this/repo/asic/alpharoute/sky130.patch
pip install numpy rustworkx tqdm
```

`setRC.tcl` is in the `flow/platforms/sky130hd` folder of [OpenROAD-flow-scripts](https://github.com/The-OpenROAD-Project/OpenROAD-flow-scripts). From the folder of this repo

```
export PDK=/path/to/sky130A
export AR=/path/to/AlphaRoute_Extended_Version
export SETRC=/path/to/setRC.tcl
./asic/alpharoute/run.sh
```

The OpenROAD output is moved to `out_openroad` and the new output goes to `out`. The files from the finished run are in `results`.
