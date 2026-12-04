#!/usr/bin/env python3
# oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
# Licensed under the GNU General Public License version 3 or later. See LICENSE.
"""A/B runs of `oortclean bench`, interleaved so a change in machine load falls on every variant alike. Read-only.

Usage: ab.py --target synth [--tree PATH] [--rounds 3] [--runs 3] NAME=BINARY[:ENV=VAL,ENV=VAL] ...
THREADS=N among the ENV pairs sets that variant's --threads.
Prints, per variant, the median and range of all runs, the median system CPU, and the load average seen.
"""
import argparse, json, os, statistics, subprocess

ap = argparse.ArgumentParser()
ap.add_argument("--target", required=True)
ap.add_argument("--tree")
ap.add_argument("--rounds", type=int, default=3)
ap.add_argument("--runs", type=int, default=3)
ap.add_argument("--threads", type=int)
ap.add_argument("variants", nargs="+")
a = ap.parse_args()

variants = []
for v in a.variants:
    name, spec = v.split("=", 1)
    binary, _, envs = spec.partition(":")
    env = dict(os.environ)
    for kv in filter(None, envs.split(",")):
        k, val = kv.split("=", 1)
        env[k] = val
    variants.append((name, binary, env))

res = {n: {"s": [], "sys": [], "load": []} for n, _, _ in variants}
for r in range(a.rounds):
    order = variants if r % 2 == 0 else list(reversed(variants))
    for name, binary, env in order:
        cmd = [binary, "bench", "--json", "--runs", str(a.runs), "--only", a.target]
        if a.tree: cmd += ["--tree", a.tree]
        th = env.get("THREADS") or (str(a.threads) if a.threads else None)
        if th: cmd += ["--threads", th]
        out = json.loads(subprocess.run(cmd, env=env, capture_output=True, text=True, check=True).stdout)
        t = out["result"]["targets"][0]
        res[name]["s"] += t["seconds"]; res[name]["sys"].append(t["systemMedian"]); res[name]["load"] += t["loadBefore"]
        res[name]["entries"] = t["entries"]; res[name]["alloc"] = t["allocated"]; res[name]["mem"] = out["result"]["peakFootprintMB"]
base = None
for name, _, _ in variants:
    d = res[name]
    m = statistics.median(d["s"])
    base = base or m
    print(f"{name:24s} median {m:.3f} s ({min(d['s']):.3f} to {max(d['s']):.3f}, n={len(d['s'])}) {m / base * 100:5.1f} %  "
          f"sys {statistics.median(d['sys']):.2f} s  mem {d['mem']:.0f} MB  entries {d['entries']}  bytes {d['alloc']}  "
          f"load {min(d['load']):.1f}-{max(d['load']):.1f}")
