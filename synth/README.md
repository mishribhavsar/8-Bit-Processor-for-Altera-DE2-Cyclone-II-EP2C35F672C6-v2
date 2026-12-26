# Area and Fmax

These scripts use Yosys and nextpnr for a Lattice ECP5-45F with speed grade 6. Both can be installed with pip.

```
pip install yowasp-yosys yowasp-nextpnr-ecp5
```

| Script | Use |
|---|---|
| `area.sh top "params" label` | LUT and FF count of one core without the instruction ROM and data RAM |
| `fmax.sh top "params" label seed` | Places and routes one core and prints Fmax |

To run all the configurations

```
echo "config,top,lut4,ff,ccu2c" > area.csv
cat area_configs.txt | xargs -P 2 -I{} bash -c 'IFS="|" read l t p <<< "{}"; ./area.sh $t "$p" $l' >> area.csv

echo "config,top,seed,fmax_mhz" > fmax.csv
for s in 1 2 3; do sed "s/\$/|$s/" fmax_configs.txt; done | \
  xargs -P 2 -I{} bash -c 'IFS="|" read l t p s <<< "{}"; ./fmax.sh $t "$p" $l $s' >> fmax.csv
```

One place and route run takes about 2 minutes. The result changes by about 5% with the seed so I used the median of 3 seeds. The `full_a` rows in `fmax.csv` are for the v2 core before the last timing change.
