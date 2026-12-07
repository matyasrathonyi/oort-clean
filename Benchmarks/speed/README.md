# speed

How fast oort clean scans and how fast it feels. Results and method: `docs/PERFORMANCE.md`.

`oortclean bench` repeats the app's own scans in one process and prints the median and range. It reads only; its
saved index goes to a temporary folder (or to `--store DIR`, kept there).

```sh
swift build -c release
.build/release/oortclean bench --runs 7                          # /Applications, home, Overview
.build/release/oortclean bench --only synth --tree PATH          # a generated tree, see below
.build/release/oortclean bench --only first-scan,launch --runs 7 # time to first pixels and partial results
```

Targets: `synth` (needs `--tree`), `applications`, `home` (the home folder as the app scans it, protected folders
not entered), `overview` (the whole volume, as the Overview reads it), `home-again` and `overview-again` (a full
scan with the earlier scan's state at hand), `first-scan` (a first-ever Overview: time to the first partial result
and to the full one, and how long the main thread is held), `launch` (a launch with a saved index: time to the saved
Overview and to the fresh one from the file-system event history). With `--tree`, the generated tree is left out
of `home` and `overview`.

`apps` times the Apps tab's whole read (`AppsReader.read`): the first read in the process, reads again, and reads
again with the folder sizes kept between reads (`AppSizeCache`; `--no-cache` leaves that out). With `--tree PATH` it
reads `PATH/Applications` with `PATH/home` as the home folder. `--dump FILE` writes the last report in a fixed order,
to compare two builds. `mkapps.py PATH` makes such a tree: 200 fake apps (two with 150,000 and 80,000 files), hard
links, clones, symlinks, nested helpers, support files and leftovers of removed apps.

```sh
python3 Benchmarks/speed/mkapps.py PATH
.build/release/oortclean bench --only apps --tree PATH --runs 5 --dump /tmp/apps.json
```

`ab.py` runs two or more binaries or settings interleaved, so a change in machine load falls on each alike:

```sh
python3 Benchmarks/speed/ab.py --target synth --tree PATH before=/path/to/old/oortclean after=.build/release/oortclean
python3 Benchmarks/speed/ab.py --target overview t4=.build/release/oortclean t6=.build/release/oortclean:THREADS=6
```

`h2h.py` does the same for whole commands, for example `oortclean scan` against dua:

```sh
python3 Benchmarks/speed/h2h.py --rounds 7 "dua=dua --format bytes PATH" "oortclean=.build/release/oortclean scan PATH --top 3"
```

The generated tree (1,000,000 files in 10,000 folders, 1,000 hard links, 100 clones, 3 GB) comes from
`Benchmarks/scan-bench`: `swift build -c release && .build/release/scanbench synth PATH 1000000`.
