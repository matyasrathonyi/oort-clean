#!/usr/bin/env python3
# oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
# Licensed under the GNU General Public License version 3 or later. See LICENSE.
"""Head-to-head of whole commands (oortclean against another tool), interleaved so a change in machine load falls
on each alike. Each run is under /usr/bin/time -l. Give read-only commands only.

Usage: h2h.py [--rounds 7] NAME='command ...' ...
Prints per command: median wall time and range, median kernel CPU time, median peak footprint, the load average seen,
and the last line of its output."""
import argparse, os, re, statistics, subprocess
ap = argparse.ArgumentParser(); ap.add_argument("--rounds", type=int, default=5); ap.add_argument("cmds", nargs="+")
a = ap.parse_args()
cmds = [c.split("=", 1) for c in a.cmds]
res = {n: {"w": [], "s": [], "m": [], "out": "", "load": []} for n, _ in cmds}
for r in range(a.rounds):
    order = cmds if r % 2 == 0 else list(reversed(cmds))
    for n, c in order:
        res[n]["load"].append(os.getloadavg()[0])
        p = subprocess.run(["/usr/bin/time", "-l", "/bin/sh", "-c", c], capture_output=True, text=True, errors="replace")
        e = p.stderr
        res[n]["w"].append(float(re.search(r"([\d.]+) real", e).group(1)))
        res[n]["s"].append(float(re.search(r"([\d.]+) sys", e).group(1)))
        res[n]["m"].append(int(re.search(r"(\d+)\s+peak memory footprint", e).group(1)) / 1e6)
        res[n]["out"] = p.stdout.strip().splitlines()[-1][:90] if p.stdout.strip() else ""
for n, _ in cmds:
    d = res[n]
    print(f"{n:14s} wall {statistics.median(d['w']):.3f} s ({min(d['w']):.3f} to {max(d['w']):.3f}, n={len(d['w'])})  "
          f"sys {statistics.median(d['s']):.2f}  peak {statistics.median(d['m']):.1f} MB ({min(d['m']):.1f} to {max(d['m']):.1f})  "
          f"load {min(d['load']):.1f}-{max(d['load']):.1f}  | {d['out']}")
