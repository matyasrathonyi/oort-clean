#!/usr/bin/env python3
"""Runs every walker and reference tool on one tree, several times, under /usr/bin/time -l.

Usage: bench.py TREE ROOTS_FILE OUT_JSONL [--runs 5] [--only v1,v2]
Each output line is one run: tree, variant, run, wall/user/sys seconds, max RSS, peak footprint, load before, and
the walker's own counts. Variants run in a shuffled order each round so a disturbance spreads across them.
"""
import json, os, random, re, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
BIN = os.path.join(HERE, ".build/release/scanbench")
NCPU = os.cpu_count()

def variants(roots):
    w = lambda *a: [BIN, "walk", *a]
    v = {
        "a-filemanager": w("fm"),
        "b-fts": w("fts"),
        "b2-nftw": w("nftw"),
        "c-readdir+fstatat": w("readdir"),
        f"c2-readdir+fstatat-par{NCPU}": w("readdir-par", "--threads", str(NCPU)),
        "d-bulk": w("bulk"),
        "d-bulk-honest": w("bulk", "--honest"),
    }
    for t in (2, 4, 8, NCPU):
        v[f"e-bulk-par{t}"] = w("bulk-par", "--threads", str(t))
    v["e-bulk-par4-honest"] = w("bulk-par", "--threads", "4", "--honest")
    v[f"e-bulk-par{NCPU}-honest"] = w("bulk-par", "--threads", str(NCPU), "--honest")
    v["d-bulk-keep-dirs"] = w("bulk", "--keep", "dirs")
    v["d-bulk-keep-files"] = w("bulk", "--keep", "files")
    # Reference tools, run through scanbench exec so they inherit the no-download policy.
    v["ref-du-skx"] = [BIN, "exec", "/usr/bin/du", "-skxc", *roots]
    v["ref-find-xdev"] = [BIN, "exec", "/usr/bin/find", *roots, "-xdev"]
    return v

TIME_RE = re.compile(r"^\s*([\d.]+) real\s+([\d.]+) user\s+([\d.]+) sys", re.M)

def run_one(cmd, variant):
    p = subprocess.run(["/usr/bin/time", "-l", *cmd], capture_output=True, text=True, errors="replace")
    err = p.stderr
    m = TIME_RE.search(err)
    rec = {"wall": float(m.group(1)), "user": float(m.group(2)), "sys": float(m.group(3))}
    rss = re.search(r"(\d+)\s+maximum resident set size", err)
    peak = re.search(r"(\d+)\s+peak memory footprint", err)
    rec["maxrss"] = int(rss.group(1)) if rss else None
    rec["peakfootprint"] = int(peak.group(1)) if peak else None
    if variant.startswith("ref-find"):
        lines = p.stdout.count("\n")
        rec["out"] = {"entries": lines}
        rec["stderr_lines"] = sum(1 for l in err.splitlines() if l.startswith("find:"))
    elif variant.startswith("ref-du"):
        total = [l for l in p.stdout.splitlines() if l.endswith("\ttotal")]
        rec["out"] = {"allocUniqueInodes": int(total[0].split()[0]) * 1024 if total else None}
        rec["stderr_lines"] = sum(1 for l in err.splitlines() if l.startswith("du:"))
    else:
        rec["out"] = json.loads(p.stdout.strip().splitlines()[-1])
    return rec

def main():
    a = sys.argv[1:]
    tree, roots_file, out = a[0], a[1], a[2]
    runs = int(a[a.index("--runs") + 1]) if "--runs" in a else 5
    only = a[a.index("--only") + 1].split(",") if "--only" in a else None
    roots = [l for l in open(roots_file).read().splitlines() if l]
    vs = variants(roots)
    for k in list(vs):
        vs[k] = vs[k] if vs[k][1] == "exec" else vs[k] + ["--roots-file", roots_file]
    if only:
        vs = {k: v for k, v in vs.items() if k in only}
    rnd = random.Random(57)
    with open(out, "a") as f:
        # Round 0 warms the cache and is kept, labelled, but not used for medians.
        for r in range(0, runs + 1):
            order = list(vs)
            rnd.shuffle(order)
            for k in order:
                load = os.getloadavg()[0]
                rec = run_one(vs[k], k)
                rec.update({"tree": tree, "variant": k, "run": r, "load1": round(load, 2)})
                f.write(json.dumps(rec, sort_keys=True) + "\n")
                f.flush()
            print(f"{tree} round {r} done, load {os.getloadavg()[0]:.2f}", flush=True)

if __name__ == "__main__":
    main()
