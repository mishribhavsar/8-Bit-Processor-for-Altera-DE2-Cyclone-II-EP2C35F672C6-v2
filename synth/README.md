# Area and Fmax (open-source FPGA flow)

Yosys + nextpnr for a Lattice ECP5-45F (speed 6). The flow is installed with
`pip install yowasp-yosys yowasp-nextpnr-ecp5` (no other tools needed).

| Script | What it does |
|---|---|
| `area.sh top "params" label` | synthesizes one core with the instruction ROM and data RAM black-boxed (`bb.v`), prints LUT4 / FF / carry cells |
| `fmax.sh top "params" label seed` | synthesizes one core with its memories, places and routes it, prints the register-to-register Fmax |

Run every configuration:

```
echo "config,top,lut4,ff,ccu2c" > area.csv
cat area_configs.txt | xargs -P 2 -I{} bash -c 'IFS="|" read l t p <<< "{}"; ./area.sh $t "$p" $l' >> area.csv

echo "config,top,seed,fmax_mhz" > fmax.csv
for s in 1 2 3; do sed "s/\$/|$s/" fmax_configs.txt; done | \
  xargs -P 2 -I{} bash -c 'IFS="|" read l t p s <<< "{}"; ./fmax.sh $t "$p" $l $s' >> fmax.csv
```

Place and route takes about 2 minutes per run. Results vary by about ±5% between
placement seeds, so the README reports the median of 3 seeds.

`fmax.csv` also has `full_a`: the v2 core one step before the final one, when the
load/store unit still used the older-store check of the same cycle
(the commit before the registered store check). It is the baseline for the last timing step.
