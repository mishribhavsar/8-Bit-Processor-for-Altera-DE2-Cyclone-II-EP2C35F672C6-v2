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

plt.rcParams.update({"figure.dpi": 120, "font.size": 10})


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
    v1 = [rows["v1"][b]["cyc_pipe"] / rows["v1"][b]["cyc_ooo"] for b in BENCH]
    v2 = [rows["full"][b]["cyc_pipe"] / rows["full"][b]["cyc_ooo"] for b in BENCH]
    x = range(len(BENCH) + 1)
    fig, ax = plt.subplots(figsize=(8, 4))
    ax.bar([i - 0.2 for i in x], v1 + [gmean(v1)], 0.4, label="OoO v1")
    ax.bar([i + 0.2 for i in x], v2 + [gmean(v2)], 0.4, label="OoO v2")
    ax.axhline(1, color="k", linewidth=0.8, linestyle="--")
    ax.set_xticks(list(x))
    ax.set_xticklabels(BENCH + ["geomean"], rotation=30)
    ax.set_ylabel("Pipeline cycles / OoO cycles")
    ax.set_title("Cycle speedup of the out-of-order core over the 3-stage pipeline")
    ax.legend()
    ax.grid(axis="y", alpha=0.3)
    fig.tight_layout()
    fig.savefig("docs/images/speedup.png")


def fig_topdown(rows):
    cats = [("retiring", "td_retiring"), ("bad speculation", "td_badspec"), ("frontend", "td_frontend"),
            ("backend memory", "td_be_mem"), ("backend MUL/DIV", "td_be_md"), ("backend other", "td_be_core")]
    fig, ax = plt.subplots(figsize=(11, 4.2))
    labels, xs = [], []
    k = 0
    for b in BENCH:
        for cfg, tag in (("v1_like", "off"), ("full", "v2")):
            labels.append(tag)
            xs.append(k)
            k += 1
        k += 0.6
    for n, (name, key) in enumerate(cats):
        base = []
        vals = []
        i = 0
        for b in BENCH:
            for cfg in ("v1_like", "full"):
                r = rows[cfg][b]
                vals.append(r[key] / r["cyc_ooo"])
                base.append(sum(r[c[1]] for c in cats[:n]) / r["cyc_ooo"])
        ax.bar(xs, vals, 0.8, bottom=base, label=name, color=f"C{n}")
    ax.set_xticks(xs)
    ax.set_xticklabels(labels, fontsize=8)
    for n, b in enumerate(BENCH):
        ax.text((xs[2 * n] + xs[2 * n + 1]) / 2, -0.13, b, ha="center", va="top",
                transform=ax.get_xaxis_transform())
    ax.set_ylabel("Fraction of dispatch slots")
    ax.set_title("Top-down breakdown (off = all v2 features off)")
    ax.legend(fontsize=8, loc="upper left", bbox_to_anchor=(1.01, 1))
    ax.set_ylim(0, 1)
    fig.tight_layout()
    fig.savefig("docs/images/topdown.png")


def fig_ablation(rows):
    full = {b: rows["full"][b]["cyc_ooo"] for b in BENCH}
    cfgs = [("no_flagren", "no FLAGS renaming"), ("no_fuse", "no fusion"), ("no_memdep", "loads wait for stores"),
            ("no_early", "recovery at commit"), ("btfn", "static BTFN"), ("gshare", "gshare only"),
            ("bimodal", "bimodal only"), ("rob4", "ROB 4"), ("no_lspipe", "1-stage load/store"),
            ("rob16", "ROB 16")]
    vals = [100 * (gmean([rows[c][b]["cyc_ooo"] / full[b] for b in BENCH]) - 1) for c, _ in cfgs]
    fig, ax = plt.subplots(figsize=(7, 4))
    ax.barh(range(len(cfgs)), vals)
    ax.set_yticks(range(len(cfgs)))
    ax.set_yticklabels([l for _, l in cfgs])
    ax.invert_yaxis()
    ax.axvline(0, color="k", linewidth=0.8)
    ax.set_xlabel("Change in cycles vs v2 (%, geomean of 8 benchmarks)")
    ax.set_title("Ablation")
    ax.grid(axis="x", alpha=0.3)
    fig.tight_layout()
    fig.savefig("docs/images/ablation.png")


def main():
    rows, fmax = load()
    fig_speedup(rows, fmax)
    fig_topdown(rows)
    fig_ablation(rows)
    print("fmax medians:", {k: round(v, 1) for k, v in sorted(fmax.items())})
    for cfg in ("v1", "full"):
        sp = [rows[cfg][b]["cyc_pipe"] / rows[cfg][b]["cyc_ooo"] for b in BENCH]
        print(cfg, "cycle speed-up geomean %.2f" % gmean(sp), " min %.2f max %.2f" % (min(sp), max(sp)))
        if cfg in fmax and "pipe" in fmax:
            tt = [s * fmax[cfg] / fmax["pipe"] for s in sp]
            print(cfg, "time speed-up geomean %.2f" % gmean(tt), " min %.2f max %.2f" % (min(tt), max(tt)))


if __name__ == "__main__":
    main()
