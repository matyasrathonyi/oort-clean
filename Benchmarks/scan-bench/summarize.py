#!/usr/bin/env python3
"""Turns bench.py output into markdown tables: median and range per tree and variant, and an agreement check.

Usage: summarize.py RESULTS.jsonl [--load-max 6]
Round 0 (cache warm-up) is left out of the medians. Runs that started with a 1-minute load above --load-max are
listed and left out when at least 5 others remain.
"""
import json, statistics, sys
from collections import defaultdict

path = sys.argv[1]
load_max = float(sys.argv[sys.argv.index("--load-max") + 1]) if "--load-max" in sys.argv else 6.0
rows = [json.loads(l) for l in open(path)]
by = defaultdict(list)
for r in rows:
    by[(r["tree"], r["variant"])].append(r)

def fmt_range(xs, nd=2):
    xs = sorted(xs)
    return f"{statistics.median(xs):.{nd}f} ({xs[0]:.{nd}f}-{xs[-1]:.{nd}f})"

trees = list(dict.fromkeys(r["tree"] for r in rows))
for tree in trees:
    print(f"\n### {tree}\n")
    print("| Variant | Wall s, median (min-max) | Walk ms (own timer) | User s | Sys s | Max RSS MB | Peak footprint MB | n |")
    print("|---|---|---|---|---|---|---|---|")
    keys = sorted(k for k in by if k[0] == tree)
    keys.sort(key=lambda k: statistics.median(r["wall"] for r in by[k] if r["run"] > 0))
    disturbed = []
    for k in keys:
        rs = [r for r in by[k] if r["run"] > 0]
        calm = [r for r in rs if r["load1"] <= load_max]
        if len(calm) >= 5:
            disturbed += [(k[1], r["run"], r["load1"]) for r in rs if r["load1"] > load_max]
            rs = calm
        own = [r["out"]["ms"] for r in rs if "ms" in r["out"]]
        own_s = fmt_range(own, 0) if own else "n/a"
        pk = [r["peakfootprint"] / 1e6 for r in rs if r["peakfootprint"]]
        print(f"| {k[1]} | {fmt_range([r['wall'] for r in rs])} | {own_s} | {statistics.median(r['user'] for r in rs):.2f} "
              f"| {statistics.median(r['sys'] for r in rs):.2f} | {statistics.median(r['maxrss'] / 1e6 for r in rs):.1f} "
              f"| {statistics.median(pk):.1f} | {len(rs)} |")
    if disturbed:
        print(f"\nLeft out (load above {load_max}): " + ", ".join(f"{v} run {n} (load {l})" for v, n, l in disturbed))
    # Agreement: does every run of every walker report the same totals?
    print("\nAgreement (all runs, warm-up included):\n")
    print("| Variant | entries | files | dirs | links | logical B | allocated B | alloc, hard links once B | errors |")
    print("|---|---|---|---|---|---|---|---|---|")
    for k in sorted(k for k in by if k[0] == tree):
        outs = by[k]
        def vals(key):
            s = sorted({o["out"].get(key) for o in outs if o["out"].get(key) is not None})
            return " / ".join(f"{x:,}" for x in s) if s else ""
        err = sorted({o["out"].get("errors", o.get("stderr_lines")) for o in outs})
        print(f"| {k[1]} | {vals('entries')} | {vals('files')} | {vals('dirs')} | {vals('links')} | {vals('logical')} "
              f"| {vals('allocated')} | {vals('allocUniqueInodes')} | {' / '.join(map(str, err))} |")
