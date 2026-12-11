#!/usr/bin/env python3
"""make_tables.py -- markdown tables for the README from sim/bench.csv,
synth/fmax.csv (median over seeds) and synth/area.csv.

usage: python3 tools/make_tables.py      (run from the repository root)
"""
import csv
import math
import statistics
from collections import defaultdict

BENCH = ["sort", "count_gt", "hist", "scale", "pattern", "alu_loop", "mul_loop", "muldiv_mix"]


def gmean(xs):
    return math.exp(sum(math.log(x) for x in xs) / len(xs))


rows = defaultdict(dict)
for r in csv.DictReader(open("sim/bench.csv")):
    rows[r["config"]][r["bench"]] = {k: (int(v) if v.isdigit() else v) for k, v in r.items()}
fl = defaultdict(list)
for r in csv.DictReader(open("synth/fmax.csv")):
    if r["fmax_mhz"] not in ("", "NA"):
        fl[r["config"]].append(float(r["fmax_mhz"]))
fmax = {k: statistics.median(v) for k, v in fl.items()}
area = {r["config"]: r for r in csv.DictReader(open("synth/area.csv"))}

cyc = lambda c, b: rows[c][b]["cyc_ooo"]
pipe = lambda b: rows["full"][b]["cyc_pipe"]
instr = lambda b: rows["full"][b]["instr"]

import sys
if "--values" in sys.argv:
    sc = [pipe(b) / cyc("full", b) for b in BENCH]
    s3 = [pipe(b) / cyc("v1", b) for b in BENCH]
    t4 = [x * fmax["full"] / fmax["pipe"] for x in sc]
    t3 = [x * fmax["v1"] / fmax["pipe"] for x in s3]
    f1 = [float(r["fmax_mhz"]) for r in csv.DictReader(open("synth/fmax.csv")) if r["config"] == "full" and r["seed"] == "1"]
    print(f"F_V1={fmax['v1']:.1f} F_PIPE={fmax['pipe']:.1f} F_V4={fmax['full']:.1f} F_FIRST=31.0 F_V4_S1={f1[0]:.1f}")
    print(f"V1_CYC={gmean(s3):.2f} V4_CYC={gmean(sc):.2f} V1_TIME={gmean(t3):.2f} V4_TIME={gmean(t4):.2f}")
    print(f"V1_WINS={sum(x > 1 for x in t3)} V4_WINS={sum(x > 1 for x in t4)} CLK_GAP={round(100 * (1 - fmax['full'] / fmax['pipe']))}")
    sys.exit()

print("### per benchmark\n")
print("| Benchmark | Instructions | Pipeline cycles | v1 cycles | v2 cycles | v2 IPC | v2 vs pipeline: cycles | v2 vs pipeline: run time |")
print("|---|---|---|---|---|---|---|---|")
sp_c, sp_t, sp_c3, sp_t3 = [], [], [], []
for b in BENCH:
    c = pipe(b) / cyc("full", b)
    t = c * fmax["full"] / fmax["pipe"]
    sp_c.append(c); sp_t.append(t)
    sp_c3.append(pipe(b) / cyc("v1", b)); sp_t3.append(sp_c3[-1] * fmax["v1"] / fmax["pipe"])
    print(f"| `{b}` | {instr(b)} | {pipe(b)} | {cyc('v1', b)} | {cyc('full', b)} | {instr(b) / cyc('full', b):.2f} | {c:.2f}x | {t:.2f}x |")
print(f"| geomean | | | | | | {gmean(sp_c):.2f}x | {gmean(sp_t):.2f}x |")
print(f"\nv1 vs pipeline: cycles geomean {gmean(sp_c3):.2f}x (min {min(sp_c3):.2f}, max {max(sp_c3):.2f}), "
      f"run time geomean {gmean(sp_t3):.2f}x (min {min(sp_t3):.2f}, max {max(sp_t3):.2f})")
print(f"v2 vs pipeline: cycles min {min(sp_c):.2f} max {max(sp_c):.2f}; run time min {min(sp_t):.2f} max {max(sp_t):.2f}; "
      f"faster in run time on {sum(t > 1 for t in sp_t)} of 8")
print(f"v2 vs v1: cycles geomean {gmean([cyc('v1', b) / cyc('full', b) for b in BENCH]):.2f}x, "
      f"run time geomean {gmean([cyc('v1', b) / fmax['v1'] / (cyc('full', b) / fmax['full']) for b in BENCH]):.2f}x")

print("\n### cores\n")
print("| Core | LUT4 | FF | Fmax (MHz) | seeds |")
print("|---|---|---|---|---|")
for c, name in [("single", "single-cycle"), ("pipe", "3-stage pipeline"), ("v1", "out-of-order v1"), ("full", "out-of-order v2")]:
    a = area.get(c, {})
    print(f"| {name} | {a.get('lut4', '?')} | {a.get('ff', '?')} | {fmax.get(c, float('nan')):.1f} | {len(fl.get(c, []))} |")

print("\n### ablation\n")
print("| Configuration | Cycles vs v2 (geomean) | LUT4 | FF | Fmax (MHz, median of 3 seeds) |")
print("|---|---|---|---|---|")
for c, name in [("full", "v2 (all on)"), ("no_flagren", "no flag renaming"), ("no_fuse", "no fusion"),
                ("btfn", "static BTFN"), ("bimodal", "bimodal only"), ("gshare", "gshare only"),
                ("no_early", "recover at commit"), ("no_memdep", "loads wait for older stores"),
                ("no_lspipe", "1-stage load/store unit"), ("rob4", "ROB 4"), ("rob16", "ROB 16"), ("rob32", "ROB 32")]:
    g = gmean([cyc(c, b) / cyc("full", b) for b in BENCH])
    a = area.get(c, {})
    fm = f"{fmax[c]:.1f}" if len(fl.get(c, [])) >= 3 else "-"
    print(f"| {name} | {100 * (g - 1):+.1f}% | {a.get('lut4', '-')} | {a.get('ff', '-')} | {fm} |")

print("\n### ROB sweep (geomean IPC)\n")
for c in ("rob4", "full", "rob16", "rob32"):
    print(c, f"{gmean([instr(b) / cyc(c, b) for b in BENCH]):.3f}", area.get(c, {}).get("lut4"))
