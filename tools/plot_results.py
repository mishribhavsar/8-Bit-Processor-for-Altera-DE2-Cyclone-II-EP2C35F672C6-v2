#!/usr/bin/env python3
"""plot_results.py -- README figures from sim/bench.csv, synth/fmax.csv, synth/area.csv

usage: python3 tools/plot_results.py      (run from the repository root)
"""
import csv
import math
import statistics
from collections import defaultdict

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

BENCH = ["sort", "count_gt", "hist", "scale", "pattern", "alu_loop", "mul_loop", "muldiv_mix"]
BLUE, ORANGE, AQUA, YELLOW, MAGENTA, GREEN, VIOLET, RED = (
    "#257de0", "#f47230", "#00b894", "#f2a600", "#ee7fac", "#008a17", "#6a4ce2", "#ec4647")
GRAY, INK, INK2, GRID = "#9c9c9c", "#191919", "#666666", "#e6e6e6"

plt.rcParams.update({
    "font.family": "DejaVu Sans", "font.size": 10, "axes.edgecolor": INK2, "axes.labelcolor": INK,
    "xtick.color": INK2, "ytick.color": INK2, "axes.spines.top": False, "axes.spines.right": False,
    "axes.grid": True, "axes.grid.axis": "y", "grid.color": GRID, "grid.linewidth": 0.8,
    "axes.axisbelow": True, "legend.frameon": False, "figure.dpi": 150,
})


def load():
    rows = defaultdict(dict)
    for r in csv.DictReader(open("sim/bench.csv")):
        rows[r["config"]][r["bench"]] = {k: (int(v) if v.lstrip("-").isdigit() else v) for k, v in r.items()}
    fmax = defaultdict(list)
    try:
        for r in csv.DictReader(open("synth/fmax.csv")):
            if r["fmax_mhz"] not in ("", "NA"):
                fmax[r["config"]].append(float(r["fmax_mhz"]))
    except FileNotFoundError:
        pass
    fmax = {k: statistics.median(v) for k, v in fmax.items()}
    return rows, fmax


def gmean(xs):
    return math.exp(sum(math.log(x) for x in xs) / len(xs))


def bars(ax, groups, series, width=0.8):
    n = len(series)
    w = width / n
    for k, (label, color, vals) in enumerate(series):
        xs = [i + (k - (n - 1) / 2) * w for i in range(len(groups))]
        ax.bar(xs, vals, w - 0.03, color=color, label=label, edgecolor="white", linewidth=1)
    ax.set_xticks(range(len(groups)))
    ax.set_xticklabels(groups, rotation=30, ha="right")


def fig_speedup(rows, fmax):
    have_f = all(k in fmax for k in ("pipe", "v3", "full"))
    fig, axes = plt.subplots(1, 2 if have_f else 1, figsize=(11 if have_f else 6, 3.8), squeeze=False)
    ax = axes[0][0]
    v3 = [rows["v3"][b]["cyc_pipe"] / rows["v3"][b]["cyc_ooo"] for b in BENCH]
    v4 = [rows["full"][b]["cyc_pipe"] / rows["full"][b]["cyc_ooo"] for b in BENCH]
    bars(ax, BENCH + ["geomean"], [("OoO v3", GRAY, v3 + [gmean(v3)]), ("OoO v4", BLUE, v4 + [gmean(v4)])])
    ax.axhline(1, color=INK, linewidth=1)
    ax.set_ylabel("speed-up over the in-order pipeline")
    ax.set_title("Clock cycles", loc="left", fontsize=11, color=INK)
    ax.legend(loc="upper left")
    if have_f:
        ax = axes[0][1]
        t = lambda cfg, b, cyc: cyc / fmax[cfg]
        v3t = [(rows["v3"][b]["cyc_pipe"] / fmax["pipe"]) / (rows["v3"][b]["cyc_ooo"] / fmax["v3"]) for b in BENCH]
        v4t = [(rows["full"][b]["cyc_pipe"] / fmax["pipe"]) / (rows["full"][b]["cyc_ooo"] / fmax["full"]) for b in BENCH]
        bars(ax, BENCH + ["geomean"], [("OoO v3", GRAY, v3t + [gmean(v3t)]), ("OoO v4", BLUE, v4t + [gmean(v4t)])])
        ax.axhline(1, color=INK, linewidth=1)
        ax.set_title("Run time (cycles / Fmax)", loc="left", fontsize=11, color=INK)
        ax.text(0, 1.0, f"Fmax on ECP5: pipeline {fmax['pipe']:.0f} MHz, v3 {fmax['v3']:.0f} MHz, v4 {fmax['full']:.0f} MHz",
                transform=ax.transAxes, fontsize=8.5, color=INK2, va="bottom")
        ax.legend(loc="upper left", bbox_to_anchor=(0, 0.94))
    fig.tight_layout()
    fig.savefig("docs/images/speedup.png")


def fig_topdown(rows):
    cats = [("retiring", "td_retiring", BLUE), ("bad speculation", "td_badspec", RED),
            ("frontend", "td_frontend", YELLOW), ("backend: memory", "td_be_mem", AQUA),
            ("backend: MUL/DIV", "td_be_md", VIOLET), ("backend: other", "td_be_core", GRAY)]
    fig, ax = plt.subplots(figsize=(11, 3.8))
    w = 0.38
    for i, b in enumerate(BENCH):
        for k, cfg in enumerate(("v3_like", "full")):
            r = rows[cfg][b]
            x = i + (k - 0.5) * (w + 0.04)
            base = 0
            for name, key, col in cats:
                v = r[key] / r["cyc_ooo"]
                ax.bar(x, v, w, bottom=base, color=col, edgecolor="white", linewidth=1,
                       label=name if (i == 0 and k == 0) else None)
                base += v
            ax.text(x, 1.02, "off" if k == 0 else "v4", ha="center", fontsize=8, color=INK2)
    ax.set_xticks(range(len(BENCH)))
    ax.set_xticklabels(BENCH)
    ax.set_ylim(0, 1.1)
    ax.set_ylabel("share of dispatch slots")
    ax.set_title("Top-down breakdown of the out-of-order core (left bar: v4 features off, right bar: v4)",
                 loc="left", fontsize=11, color=INK)
    ax.legend(ncol=6, loc="upper center", bbox_to_anchor=(0.5, -0.12), fontsize=9)
    fig.tight_layout()
    fig.savefig("docs/images/topdown.png")


def fig_ablation(rows):
    full = {b: rows["full"][b]["cyc_ooo"] for b in BENCH}
    cfgs = [("no_flagren", "no flag renaming"), ("no_fuse", "no fusion"), ("no_memdep", "no memory disambiguation"),
            ("no_early", "recover at commit"), ("btfn", "static BTFN"), ("gshare", "gshare only"),
            ("bimodal", "bimodal only"), ("rob4", "ROB 4"), ("no_lspipe", "1-stage load/store unit"),
            ("rob16", "ROB 16")]
    vals = [(lab, gmean([rows[c][b]["cyc_ooo"] / full[b] for b in BENCH])) for c, lab in cfgs]
    fig, ax = plt.subplots(figsize=(7, 3.6))
    ys = range(len(vals))
    ax.barh(list(ys), [100 * (v - 1) for _, v in vals], 0.6,
            color=[BLUE if v >= 1 else AQUA for _, v in vals], edgecolor="white")
    for y, (lab, v) in zip(ys, vals):
        ax.text(100 * (v - 1) + (0.6 if v >= 1 else -0.6), y, f"{100 * (v - 1):+.1f}%", va="center",
                ha="left" if v >= 1 else "right", fontsize=9, color=INK)
    ax.set_yticks(list(ys))
    ax.set_yticklabels([l for l, _ in vals])
    ax.invert_yaxis()
    ax.axvline(0, color=INK, linewidth=1)
    ax.grid(axis="x", color=GRID)
    ax.grid(axis="y", visible=False)
    ax.set_xlabel("change in clock cycles vs. v4 (geomean of 8 benchmarks)")
    ax.set_title("Ablation: change one thing at a time", loc="left", fontsize=11, color=INK)
    lo = min(100 * (v - 1) for _, v in vals)
    ax.set_xlim(min(lo - 8, -10), max(100 * (v - 1) for _, v in vals) + 12)
    fig.tight_layout()
    fig.savefig("docs/images/ablation.png")


def main():
    rows, fmax = load()
    fig_speedup(rows, fmax)
    fig_topdown(rows)
    fig_ablation(rows)
    print("fmax medians:", {k: round(v, 1) for k, v in sorted(fmax.items())})
    for cfg in ("v3", "full"):
        sp = [rows[cfg][b]["cyc_pipe"] / rows[cfg][b]["cyc_ooo"] for b in BENCH]
        print(cfg, "cycle speed-up geomean %.2f" % gmean(sp), " min %.2f max %.2f" % (min(sp), max(sp)))
        if cfg in fmax and "pipe" in fmax:
            tt = [s * fmax[cfg] / fmax["pipe"] for s in sp]
            print(cfg, "time speed-up geomean %.2f" % gmean(tt), " min %.2f max %.2f" % (min(tt), max(tt)))


if __name__ == "__main__":
    main()
