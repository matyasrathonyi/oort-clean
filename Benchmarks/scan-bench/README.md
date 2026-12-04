# scan-bench

A benchmark of ways to walk a folder tree on macOS. Command line only, no dependencies beyond the system, read-only
on the trees it measures. It never downloads a cloud-only file.

Walkers: `FileManager`, `fts`, `nftw`, `readdir` with `fstatat`, and `getattrlistbulk` on one or many threads.
`--honest` also reads the APFS private size, clone ids and flags.

```sh
swift build -c release
.build/release/scanbench walk bulk-par --threads 4 /Applications
```

`bench.py` runs every variant on one tree under `/usr/bin/time -l`; `summarize.py` prints medians.

Measured on an M5 Pro MacBook, macOS 27.2, warm cache, 2026-12-04: `getattrlistbulk` on 4 threads walked 1.01
million files in 0.94 s; `FileManager` took 4.00 s. Cold cache was not measured.
