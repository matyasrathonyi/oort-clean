# How fast oort clean scans and feels

Measured 2026-12-04. Labels: [M] measured here, [D] Apple documentation or SDK header, [C] read in another
project's code, [I] inferred.

## Result

The walk itself was already at the speed of the system calls it makes; it did not get faster. What changed is that
the app no longer waits for it:

- A launch shows the last Overview in about 15 ms and a fresh one, brought up to date from the file-system event
  history, in about 65 ms, instead of after a full walk of about 3 s.
- A first-ever scan shows its first partial sizes after about 45 ms and streams updates 10 times a second. It is
  not faster to finish.
- The main thread spends under 0.05 ms on each update; a 120 Hz timer on it was never late by more than about 2 ms.
- A scan with the saved state at hand does not read again the private size of large cloned files that did not
  change (0.6 to 1.7 s each for a 90 GB virtual machine disk).
- Memory of one Overview went down, and a launch from the saved index peaks at about 28 MB.

## Machine and method

- MacBook Pro M5 Pro (`Mac17,13`, 6 Super + 12 Performance cores), macOS 27.2.1, Swift 6.4, release builds.
- Load: other agents, builds and a virtual machine guest ran on the same Mac. The 1-minute load average was 4 to 7
  during the runs; each table gives it. Runs are interleaved (`Benchmarks/speed/ab.py`), so a change in load falls
  on both sides alike.
- Warm cache unless said. Each figure is the median of at least 7 runs (the A/B tables: 9) after one warm-up.
- Trees: a generated tree of 1,000,000 files in 10,000 folders (with 1,000 hard links and 100 clones; 1,012,214
  entries, 3 GB, from `Benchmarks/scan-bench`), `/Applications` (421,168 entries), the home folder as the app scans
  it (about 357,000 entries, protected folders not entered), and the whole volume as the Overview reads it (about
  1,000,000 entries). The generated tree is left out of the home and whole-volume runs.
- "Before" is `main` at c2a5a79 with only the benchmark command added. "After" is this change.
- Commands: `Benchmarks/speed/README.md`.

## Before and after

Warm walks, `ab.py`, 9 runs each side, interleaved. Median (range). Totals were equal on both sides on the stable
trees; on home and the whole volume a few files changed between runs.

| Walk | Before | After | Load |
|---|---|---|---|
| Generated tree, 1,012,214 entries | 1.19 s (1.16 to 1.32) | 1.23 s (1.16 to 1.40) | 5.3 to 6.7 |
| `/Applications`, 421,168 entries | 0.88 s (0.74 to 0.97) | 0.80 s (0.71 to 0.86) | 6.7 to 7.0 |
| Home as the app scans it, 358,376 entries | 1.70 s (1.56 to 1.89) | 1.63 s (1.52 to 1.76) | 6.6 to 7.2 |
| Whole volume as the Overview reads it, about 1,001,000 entries | 2.93 s (2.77 to 3.57) | 2.82 s (2.71 to 3.09) | 6.6 to 7.8 |

How fast it feels, `oortclean bench --only first-scan,launch --runs 7`, whole volume, load 5 to 9. "Before" has
no saved state and no partial results: the Overview appeared when the full walk ended.

| Moment | Before | After |
|---|---|---|
| Launch to the first Overview on screen | after the full walk, about 2.9 s | saved Overview: 15.2 ms (14.6 to 28.6) |
| Launch to a fresh Overview | about 2.9 s | 64.5 ms (59.5 to 194.9), replayed from the event history |
| First-ever scan, first partial result | none until the end | 44.1 ms (39.5 to 52.8), then about 25 updates |
| First-ever scan, full result | about 2.9 s (walk only) | 3.02 s (2.86 to 3.10), walk, Overview and saving the index. Not faster |
| Change on disk while the app runs | not seen until the next scan | not followed since 2026-12-07: each batch redid the whole disk's totals and the saved index (about 115% of a core for 43 minutes, measured in the app while builds ran). Seen at the next Scan. The follow is still in `OverviewSession` behind `watchChanges`, off |
| Full scan again with the earlier state, home | 1.70 s | 1.56 s median, 0.64 s when no large cloned file changed |
| Main thread per update | not measured | under 0.05 ms; a 120 Hz timer on it fired at most 2.1 ms late |
| Memory, `oortclean overview` | 46.3 MB peak | 39.0 MB peak |
| Memory, one launch from a saved index | (no such path) | 27.7 to 28.6 MB peak |
| Memory, one first-ever scan with partial results | (no such path) | 39.5 to 40.3 MB peak; 49.7 MB after 7 scans in one process |
| Saved index and Overview on disk | none | 12.9 MB |

Memory is the process's peak footprint (`ledger_phys_footprint_peak`, the figure Activity Monitor shows), in the
command-line tool, not the app.

## What was tried

### Making the walk faster

| Idea | Result |
|---|---|
| Buffer of 32 KB, 64 KB, 256 KB or 1 MB instead of 128 KB | No change beyond noise on the generated tree (99.5 to 105 %) [M] |
| Fewer attributes per entry | A bare C probe over the same folder list took the same time with 3 attributes (name, error, type) as with the scanner's 13: 1.17 against 1.10 s on 4 threads. The cost is per entry inside the kernel, not per attribute [M] |
| Opening folders relative to the parent (`openat`) | Not built. Opening every folder by full path costs 0.06 to 0.10 s of 1.1 s on the generated tree (open and close only, same probe), so the most it could save is about 5 % [M] |
| Threads | Replaced: see "Speed and memory, round 2" below, where 6 threads (one per fastest core) beat 4 on every tree. The first measurement: 4 stays best. On the generated tree: 2 threads 1.65 s, 3 1.27 s, 4 1.10 s, 6 1.06 s, 8 1.18 s, 12 1.11 s; kernel time grows with every thread (4.3 s at 4, 12.7 s at 12). On home and the whole volume 6 threads tied with 4 and used 1.3 to 1.5 times the kernel time; 3 threads were 6 to 34 % slower [M] |
| Quality of service | Worker threads at user-initiated: no change against the default. At utility the walk took 1.9 times as long, so the workers now ask for user-initiated explicitly [M] |
| Kernel lock contention | Not found without root. The walk does not churn vnodes (about 20 recycled for a million entries, `kern.num_recycledvnodes`), so the shared cost is inside APFS. dumac's author reports about 1.5 % of time in inode locking [M], [C] |
| Work stealing, struct-of-arrays, fewer allocations | The scanner spends 0.02 to 0.1 s of user time on a million entries; everything else is kernel time. There is nothing left in user space to win [M] |
| APFS directory statistics (what Storage settings uses) | No public interface. `ATTR_DIR_ALLOCSIZE` returns 0 for folders on APFS, `ATTR_DIR_DATALENGTH` is the size of the folder's own entry list, `ATTR_CMNEXT_RECURSIVE_GENCOUNT` returns 0 (it works only on folders "marked as maintain-dir-stats"), and the Data volume does not report `VOL_CAP_FMT_CLONE_MAPPING`, which `sys/attr.h` ties to "extended directory statistics, for fast directory sizing". Apple's own sizing goes through private frameworks; not used [M], [D] |
| `NSURLTotalFileAllocatedSizeKey` | A per-file key; for a folder it does not add up the subtree [D] |

What the fastest other tools do (read in their source, not run): dumac and dua also use `getattrlistbulk` with a
64 to 128 KB buffer; dumac and pdu use all cores with work stealing, dua 8 threads on macOS, diskus 3 times the
cores. None opens folders relative to the parent, none sets a quality of service, none replays FSEvents. Mole keeps
an on-disk cache that trusts a folder while its modification time is unchanged, which misses changes deeper in the
tree. dua switches a single huge folder to parallel per-entry reads when one thread waits; here the largest single
folder (a browser cache, 22,813 entries) took 0.16 s, so this was not needed [C], [M].

### Not walking

| Idea | Result |
|---|---|
| Saved index and FSEvents replay at launch | Kept. See the table above [M] |
| Showing the last Overview at once | Kept: about 15 ms to the first value, from a small JSON file next to the index [M] |
| Partial results while a first scan runs | Kept: the first after about 45 ms (a quarter of the interval), then every 100 ms, biggest first [M] |
| Handing the state over instead of copying it | Kept: a launch from the saved index went from 51 to 54 MB peak to about 28 MB [M] |
| Draining the work queue's autorelease pool per item | Kept: without it about 11 MB stayed after each save [M] |
| Keeping the private size of unchanged large cloned files | Kept. Home scans with it took 0.64 s at best against 1.56 s without, but while a virtual machine guest runs, its disk changes and every kept size is read again, which is correct: the stopped copies share blocks with it [M] |
| Skipping folders whose modification time did not change | Rejected: a folder's time changes only when its own entries change, not when a file deeper down grows [I] |
| Scanning the biggest known folders first | Not done. The replay makes a second full walk rare, and a first scan has nothing to order by. Partial results are sorted biggest first instead |

### Cold cache

Not measured on this Mac: it needs `sudo purge`. In a Tart guest (4 cores, 8 GB) with `sudo purge` before each
run, cold and warm took about the same (generated tree: before 2.72 to 3.61 s cold, after 2.63 to 3.16 s; whole
volume: before 3.81 to 4.18 s, after 3.09 to 3.78 s; 3 runs each). The guest's disk is a file on the host, and the
host keeps it in its own cache, so this is not a true cold read either. A launch from a saved index right after
`purge` in the guest showed the saved Overview in 134 to 174 ms and the fresh one in 373 to 445 ms [M].

## Speed and memory, round 2 (measured 2026-12-04, night)

Goal: `oortclean scan` at or under dua's wall time on the same tree, and a scan's peak memory cut clearly, with the
same results.

### Result

- The scanner now runs one thread per core of the fastest kind (`hw.perflevel0.physicalcpu`), at least 4 and at
  most 8: 6 on the M5 Pro. 6 threads walked 6 to 17 % faster than 4 in the in-process sweep; 7 and 8 were slower
  than 6, and 8 was slower than 4.
- A scan's peak memory on a tree with many hard links went from about 41 MB to about 20 MB. The records of hard
  links and clones are 40 bytes instead of 72, they are kept in chunks of 1,024 so growing never leaves freed
  copies behind, and the totals group them by sorting 4-byte positions instead of building a dictionary.
- Results are the same: totals and refused paths were equal, field by field, between the old and the new binary on
  the generated trees, `/Applications`, `/usr`, `/opt/homebrew`, `/System/Library/Frameworks` and
  `~/Library/Developer` (`ScanSpeedTests` checks the rules on a temporary tree, see below).
- `VolumeObjectCounts.read(mountPoint:)` gives the volume's own count of objects, files and folders at once
  (getattrlist(2), `ATTR_VOL_OBJCOUNT`, `FILECOUNT`, `DIRCOUNT`), so a whole-volume scan can show "N of M". Not
  used by the app yet.

### Method

- The same MacBook Pro M5 Pro as above, release builds, warm cache. Other builders' builds and a virtual machine
  guest ran at the same time; the 1-minute load average is given with each table.
- dua 3.1.1, the project's own release binary for `aarch64-apple-darwin`, run from a temporary folder and deleted
  after. No Rust toolchain was installed. dua uses 8 threads on macOS by default (`DEFAULT_THREADS` in its
  `src/options.rs`) [C].
- Head-to-head runs: whole commands under `/usr/bin/time -l`, the variants interleaved and their order reversed
  every round, 7 rounds unless said (`Benchmarks/speed/h2h.py`). Wall time is the median, then the range. "Peak" is
  the process's peak physical footprint.
- Trees, made in a temporary folder and deleted after:
  - "Package tree": shaped like a developer's home folder, 912,906 entries in 74,421 folders: four projects with
    `node_modules`-like trees, one of them made of hard links into a package store (160,862 hard-link entries to
    80,431 inodes), twenty source trees with git objects, deep document folders, 50,000 small images, 30 media files
    of 8 to 192 MB and 120 clones of them, 30 of which are partly rewritten.
  - "Generated tree": 1,000,000 files in 10,000 folders from `Benchmarks/scan-bench` (`scanbench synth`), 1,012,214
    entries with 1,000 hard links and 100 clones.
  - `/Applications` (421,168 entries) and `/usr` (23,042 entries), read only.
- Cold cache was not measured: it needs `sudo purge`.

### Before and after, against dua

"Before" is `main` at cfe0916, "after" is this change. Wall time, kernel CPU time, peak footprint.

| Tree | dua 3.1.1 | Before (4 threads) | After (6 threads) | Load |
|---|---|---|---|---|
| Package tree | 1.40 s (1.38 to 1.43), 10.2 s kernel, 13.4 MB | 1.40 s (1.39 to 1.45), 5.3 s, 41.2 MB | 1.30 s (1.25 to 1.87), 7.2 s, 19.6 MB | 5.7 to 6.9 |
| Package tree, 11 rounds | 1.40 s (1.38 to 1.46), 13.2 MB | 1.41 s (1.38 to 1.47), 41.2 MB | 1.27 s (1.26 to 1.42), 19.7 MB | 8.0 to 8.5 |
| Generated tree | 1.30 s (1.30 to 1.45), 9.9 s, 5.0 MB | 1.16 s (1.15 to 1.26), 4.5 s, 5.1 MB | 1.10 s (1.10 to 1.23), 6.4 s, 5.0 MB | 6.8 to 7.5 |
| `/Applications` | 0.57 s (0.56 to 0.63), 4.2 s, 10.9 MB | 0.69 s (0.68 to 0.73), 2.6 s, 12.6 MB | 0.59 s (0.57 to 0.71), 3.3 s, 11.4 MB | 7.4 to 8.1 |
| `/Applications`, again | 0.57 s (0.56 to 0.58), 11.0 MB | | 0.57 s (0.56 to 0.62), 11.4 MB | 7.0 to 7.6 |
| `/usr` | 0.04 s, 4.1 MB | 0.06 s, 5.0 MB | 0.06 s, 4.5 MB | 8.0 |

The scan is now faster than dua on both large trees and ties it on `/Applications`, with half dua's kernel time or
less. dua stays ahead on `/usr` by 0.02 s; why is below ("Fewer extended attributes"). dua still uses less memory on
the package tree (13.4 against 19.6 MB): it does not keep a per-folder index.

The whole volume as the Overview reads it, 3.2 million entries here (the temporary trees included), `ab.py
--target overview`, 3 runs after a warm-up: before 8.75 s (7.45 to 9.14), after 6.17 s (5.59 to 6.32), load 5.5 to
6.5. One `oortclean overview` each: before 8.92 s and 81.2 MB peak, after 6.85 s and 46.6 MB peak.

### Threads

`ab.py`, in-process runs, 3 rounds of 3, median (range). The fastest kind of core on the M5 Pro has 6 cores.

| Threads | Package tree (load 5.3 to 12.7) | Generated tree (load 9.4 to 12.4) | `/Applications` (load 5.4 to 6.4) |
|---|---|---|---|
| 4 | 1.398 s (1.316 to 2.028) | 1.208 s (1.146 to 1.422) | 0.638 s (0.635 to 0.644) |
| 5 | 1.257 s | 1.156 s | 0.572 s |
| 6 | 1.200 s (1.152 to 1.457) | 1.136 s (1.089 to 1.948) | 0.530 s (0.522 to 0.548) |
| 7 | 1.339 s | 1.247 s | 0.610 s |
| 8 | 1.557 s | 1.421 s | 0.629 s |
| 18 | 1.328 s | 1.144 s | not run (10: 0.603 s) |

Kernel time grows with every thread (package tree: 5.3 s at 4, 6.9 s at 6, 10.3 s at 8, 18.1 s at 18). The walk is
bound by locks in the kernel; the drop after 6 fits threads that land on the slower cores holding those locks
longer [I]. Under heavy load (load 10 to 13, an earlier sweep) more threads won on the package tree: 4 threads
2.60 s, 6 2.19 s, 8 1.91 s, 12 1.81 s, 18 1.50 s, because they take a larger share of a busy machine. The default
stays at the fastest cores: on a quiet Mac it is the fastest, and it does not crowd out the user's own work. The
bounds 4 and 8 are not measured on other Macs: 4 is what the scanner used before, 8 is dua's choice.

### Memory

Where the package tree's 41 MB went before (`heap` and `vmmap --summary` paused after the walk, and the footprint
read between the steps of the scan):

| Part | Before | After |
|---|---|---|
| After the walk | 31.0 MB | 14.8 to 16.4 MB |
| Records of hard links and clones | 161,012 records of 72 bytes in an array with room for 174,762: 12.6 MB | 160,897 records of 40 bytes in chunks: about 6.4 MB; the 115 large files in their own list |
| Freed copies the array left while it doubled ("Malloc Large (empty)", dirty) | 9.2 MB | none |
| The totals (dictionaries of groups) | plus 8.3 MB | plus 0.7 to 1.3 MB (sorted positions) |
| Peak of the process | 38.4 to 42.4 MB | 19.4 to 20.3 MB |

On the generated tree (1,012,214 entries, few hard links) the peak was already about 5 MB and stays there. The
target "under 25 MB for a million files in the command-line tool" holds on both trees.

### Tried and rejected

| Idea | Result |
|---|---|
| Opening each folder relative to its open parent (`openat`, parents kept open while their subfolders wait) | No change: 1.36 s against 1.36 s on the package tree, 8 paired runs. `open` takes about a quarter of the threads' time on that tree (1.46 of 5.45 thread-seconds at 4 threads), but the cost is in opening the folder, not in looking up its path [M], [I] |
| Fewer extended attributes | `ATTR_CMNEXT_EXT_FLAGS` costs time on some volumes: `/usr` (the sealed system volume) 0.06 s with it, 0.04 s without; `/Applications` 0.56 against 0.52 s; the package tree 1.24 against 1.23 s. The clone id costs nothing. Kept: the flags are what finds files that may share blocks and purgeable files, so leaving them out changes the totals [M] |
| Reading the private size of large shared files later or on more threads | Not done. The 150 large files of the package tree take 3 ms in all (a scan of their folders: 0.001 to 0.003 s). In the earlier guest run the slow mode was `scan --private`, which reads the private size of every file on request; the default scan does not [M] |
| Larger buffers, quality of service, fewer attributes per entry | Not tried again: see the first round above |
| No paths in the work queue (each folder's path is built from the table when a thread takes it) | Kept, though it measured no change in memory (31.0 against 30.8 MB after the walk): it removes one allocation per folder |

### Equality checks

- `ScanSpeedTests.everyTrueSizeRuleHoldsAtEveryThreadCount` builds a temporary tree with plain files, 1,500
  hard-linked inodes in two folders (more than one chunk), a group of three clones, a 16 MB file with a partial
  copy, a 64 MB sparse file with one block, a symlink, a mount point and a cloud-only folder. It checks the exact
  bytes and counts, compares the sorted grouping with the earlier dictionary grouping field by field, and checks
  that 1, 2, 6, the default and 12 threads, a save and load, and an update that reads every folder give the same
  totals.
- The old and new binaries gave equal totals on the trees listed under "Result".

### Not done here

- Keeping the live-change state on disk instead of in memory (about 16.5 MB in the app before this change; its
  records are now smaller, not measured in the app). It needs a save after every live change, which the session now
  throttles. Left for a decision.
- A guest run: the earlier comparison with dua was in a Tart guest with 4 cores. Not repeated, so the guest figures
  for this change are not measured. With 4 cores the guest gets 4 threads, as before.
- Which folder a hard-linked file is shown in. Fixed later, see "Which folder shows a hard-linked file" below.

## Which folder shows a hard-linked file

Fixed 2026-12-04. Totals were exact, but a hard-linked file, a set of clones and the shared part of large copies
were shown in the folder with the lowest id that held them, and ids follow the order the threads found folders. On
a test tree (a package store of 80,000 files, each with names in three projects' `node_modules`) the old binary put
the store's 352 MB under `store` at 1, 2 and 4 threads, under `proj2` at 6 and under `proj0` at 8 and 12.

Now the folder is the one whose path sorts first: compared part by part, each part as bytes, a folder before what
it holds (`ScanState.pathPrecedes`). It is decided after the walk, only between the folders of one group, by
walking up their parent chains, so the walk and its memory do not change. The same tree gives `proj0` at 1, 2, 4,
6, 8 and 12 threads. `ScanAttributionTests` scans one tree 20 times at 1 to 16 threads and expects equal own and
total bytes for every folder; it failed on the old rule.

Cost, `Benchmarks/speed/h2h.py`, interleaved, MacBook Pro M5 Pro, release builds, warm, `oortclean scan PATH --top
3`. Median (range):

| Tree | Rounds | Before (585548a) | After | Load |
|---|---|---|---|---|
| The test tree above: 320,000 hard-link entries to 80,000 inodes | 9 | 0.220 s (0.210 to 0.290), 1.07 s kernel, 23.0 MB | 0.220 s (0.210 to 0.250), 1.06 s, 23.0 MB | 6.0 to 6.4 |
| `/Applications` | 7 | 0.560 s (0.550 to 0.890), 3.13 s, 11.4 MB | 0.560 s (0.560 to 0.900), 3.15 s, 11.2 MB | 6.4 |

## The "frees" figure for compressed files and resource forks (measured 2026-12-05)

The APFS private size reads 0 for a file kept with transparent compression and leaves out a resource fork. On an
APFS disk image: a compressed file of 81,920 allocated bytes read 0 and deleting it freed 81,920; a file with
10 MiB of data and a 5 MiB resource fork read 10,485,760 and deleting it freed 15,794,176 (`getattrlist` gives its
allocated size as 15,728,640). The figure now adds that part when the file provably owns it (SPEC section 4).

Figures, `oortclean scan --private` and `oortclean duplicates`, on files in a temporary folder of this Mac's data
volume (no snapshots on it), before (5ccb5ff) and after:

| Item | Allocated | Frees before | Frees after |
|---|---|---|---|
| Folder with one file: 10 MiB data, 5 MiB resource fork | 15,794,176 | 10,485,760 | 15,794,176 |
| Folder with one compressed file | 86,016 | 0 | 86,016 |
| Folder with a clone pair of the fork file | 15,728,640 | 0 | 0 |
| Duplicates: each of two compressed copies, not clones | 6,803,456 | 0, "already shares its space" | 6,803,456 |
| `/Applications/Xcode.app` | 4,008,370,176 | 1,398,509,568 | 4,008,370,176 |

Cost, `Benchmarks/speed/h2h.py`, 7 interleaved rounds, MacBook Pro M5 Pro, release builds, warm, `oortclean scan
/Applications --top 3`. The default scan does not run the new code; with `--private` a file whose allocated size is
above its private size adds one in-memory check, plus a `stat` when its volume has a snapshot. Median (range):

| Command | Before (5ccb5ff) | After | Load |
|---|---|---|---|
| `scan /Applications` | 0.730 s (0.690 to 0.870), 3.98 s kernel, 11.6 MB | 0.740 s (0.690 to 0.830), 3.95 s, 11.7 MB | 3.2 to 4.2 |
| `scan /Applications --private` | 1.280 s (1.240 to 1.420), 7.03 s, 12.7 MB | 1.270 s (1.250 to 1.410), 6.98 s, 12.6 MB | 4.2 to 6.0 |

Not measured: a volume with a snapshot newer than its files (Time Machine local snapshots), where each such file
costs one more `stat`. The snapshot list itself was read and checked against `diskutil apfs listSnapshots` on the
sealed system volume.

## The "frees" figure for hard-linked files (measured 2026-12-05)

Removing one of two names of a file frees nothing, but the figure counted the file's size: the APFS private size of
a hard-linked file reads as if it had one name. Now a hard-linked file counts only when the item holds as many of
its names as its link count (SPEC section 4). The link count rides in the padding of the scan's 40-byte record of a
hard link, so the record and the saved index keep their size.

A throwaway macOS 27.2 guest, Release build, cache folders made after the guest's only local snapshot:

| Item | Allocated | Frees before (ca892b3) | Frees after | Disk's own reading |
|---|---|---|---|---|
| A cache whose 1 GB file has a second name in another folder | 1.01 GB | 1.01 GB | Zero KB, "Another name for this file stays, so removing this one frees no space." | removed by hand: -664 KB |
| A cache holding both names of a 500 MB file | 506 MB | 506 MB | 506 MB, cleaned by the app | the app's done state: "The disk gained 506 MB"; `df` 484 MB, read about 30 s earlier and later |

Cost, `Benchmarks/speed/h2h.py`, 7 interleaved rounds, the M1 Max server, release builds, warm. Tree: 80,000 small
files in a store, each with names in three projects' `node_modules` (320,000 entries). Load 5.8 to 8.1 from other
builders. Median (range):

| Command | Before (ca892b3) | After |
|---|---|---|
| `scan tree --top 3` | 0.190 s (0.190 to 0.210), 1.05 s kernel, 21.6 MB | 0.190 s (0.190 to 0.210), 1.06 s, 22.1 MB |
| `scan tree --private --top 3` | 1.210 s (1.090 to 1.250), 8.60 s, 24.6 MB | 1.180 s (1.090 to 1.270), 8.39 s, 24.7 MB |
| `scan /Applications --top 3` | 0.430 s (0.420 to 0.660), 2.95 s, 8.0 MB | 0.420 s (0.420 to 0.440), 2.92 s, 8.3 MB |

The figure for one project's `node_modules` went from 327.7 MB to Zero KB: the store keeps every file.


- `Scanner` keeps per folder what the folder holds directly, with hard links, clones and large shared files as
  separate records. Totals are worked out from those, so they come out the same as before (checked equal, field by
  field, against the old scanner on the generated tree, `/Applications`, `/System/Library/Frameworks`,
  `/opt/homebrew`, `/usr` and `~/Library/Developer`, and against `du -skx`) [M].
- `Scanner.update` reads again only the folders that changed: one level for a changed folder, the whole subtree
  where the history asks for it. It never reads inside a folder the scan did not enter (protected, mount point,
  cloud-only, firmlink).
- `IndexStore` saves the state in `~/Library/Application Support/oort clean/Index`, readable by this user only,
  never in a cloud folder. The file has a format version and a SHA-256 of its contents; a file that fails any check
  is ignored and the app scans again. It is safe to delete. It is never used for a removal decision: removal checks
  the real file again (SPEC section 3, rule 7). 12.9 MB with the Overview for the whole volume here.
- `FileEvents` replays the volume's event history since the saved event id. A different history id (the volume's
  event database was reset), dropped events, wrapped ids or a moved root mean a full scan. A stream on the Data
  volume reports `/Users/...` and `/private/var/...`, not `/System/Volumes/Data/...` [M]; paths are mapped under
  the root.
- `OverviewSession` gives the app one stream of updates: the saved Overview, then partial results or the replayed
  one, then the fresh one, and there it ends. With `watchChanges` (off; the app never turns it on since 2026-12-07)
  it then follows changes while the app runs, through a file-system event stream in the app's own process.

## What the interface calls

```swift
let session = OverviewSession(home: services.home, store: IndexStore.standard(home: services.home))
for await update in session.updates() {
    switch update {
    case .saved(let overview, let scannedAt): // show it at once, marked as from `scannedAt`
    case .progress(let p):                    // p.parts: running sizes, biggest first; p.namedSoFar
    case .ready(let overview, let source):    // the fresh Overview (.fullScan, .replay or .liveChange)
    case .failed(let message):
    }
}
// On leaving the screen or quitting: session.cancel(). A "Scan again" button: session.updates(forceFullScan: true)
// on a new session.
```

Every value is ready to show as it is; the sorting and the arithmetic happen on the session's own queue. Run the loop
on the main actor and only assign.

## The app with the session (measured 2026-12-04)

The app now runs `OverviewSession`. With `.saved` and `.ready` it hands over a summary the app makes from the folder
index while it is in memory: the Map's folders (`MapFolders`, about 60 KB for a whole small volume, saved next to the
Overview as `summary-*.bin`). The session starts before the window is built, the saved Map's tree is made off the main
thread with the decoding, and the window's first SwiftUI pass already has it.

### Launch to the first Map frame, from the saved Map

Each run logs its own marks (category `launch`), from the kernel's record of the process's start time. Median (range).

| Where | Runs | First Map frame | Before any app code ("did finish launching") |
|---|---:|---|---|
| Server iMac, M1, 60 Hz display, real window | 7 | 270 ms (264 to 280), after 309 ms (301 to 330) before the last two changes | about 160 ms |
| Tart guest, 4 cores, a software-update service busy in it | 3 | 305 ms (302 to 365), after 438 ms (419 to 795, 7 runs) before these changes | 148 to 214 ms |
| Offscreen on the MacBook (M5 Pro), no window: read, decode, tree, layout, labels, layers, commit | 8 | 53.6 ms (51.5 to 57.7) | not applicable |

The first run after a new binary is slower (610 ms on the iMac), as macOS checks it. On the iMac the rest of the way
is: 70 ms to build the window (rules, deny list, the hosting view), the first SwiftUI pass, then about 37 ms to the
committed Map. A first-ever scan shows its first blocks after 983 ms in the guest, biggest first.

### Frame pacing on real hardware

The iMac (M1, 60 Hz), 13 zoom transitions run by `OortCleanZoomBench` with 51 to 81 blocks: every frame interval
16.67 ms, no frame later than 1.5 intervals, including the first transitions after launch. Main-thread time per frame:
median 0.7 to 2.4 ms, 99th percentile up to 11.6 ms; almost all of it is the commit to the render server. The 4 ms
budget holds at the median, not at the 99th percentile. In the guest, through the whole flow (zoom, clean, put back,
free): 14 transitions, every interval 16.67 ms, main-thread time per frame median 0.1 to 5.5 ms, worst 7.0 ms.

### Memory with the Map on screen

Physical footprint after a whole-volume scan with the Map drawn, `footprint` and `heap`:

| | `main` (98ca73e) | This change |
|---|---:|---:|
| Server iMac, M1, real window | 73 MB | 66 MB |
| Tart guest | 81 MB | 84 MB |

Where it goes on the iMac, this change (66 MB):

| Part | Size |
|---|---:|
| An empty AppKit window with one SwiftUI text, same Mac | 16 MB footprint |
| Malloc, live | 37 MB |
| of which the scan state the session keeps for live changes (shared-file records 6.9 MB, then arrays of folder sizes, ids and names) | about 16.5 MB |
| of which glyph caches and other untyped allocations | 7.6 MB |
| of which the Map (nodes, placed blocks, kept folders and their paths) | about 2 MB |
| Malloc, freed but still dirty after the scan | about 10 MB, down from about 18 MB: the app now hands freed pages back after each fresh scan |
| Core Animation (layers, label images) | 2.7 MB |

In the guest 44 MB of the heap is glyph bitmaps that Core Graphics draws for SwiftUI text on the guest's software
path (`CGGlyphBuilderLockBitmaps` under RenderBox), against 7.6 MB of such allocations on the iMac. The guest figure
does not show what a real Mac uses.

The floor with the Map on screen is about 16 MB for the window, 16.5 MB for live changes, and the scan's leftovers.
50 MB would need the kept state off the heap: drop it after each save and read it back from the mapped file when the
disk changes, at the cost of a save after every live change. Not done here; `docs/SPEC.md` now names 70 MB as the
target with the Map on screen.

## Files (measured 2026-12-04)

Offscreen on the MacBook (M5 Pro), release build, `swift run -c release oortclean-shots --files-bench`: a synthetic
read of 100,000 files, nothing read from disk.

| What | Figure |
|---|---|
| The Files Map's tree from 100,000 files | 5.7 ms, 1,373 blocks |
| Select 20 files on the Map, main thread per frame | median 0.22 ms, p99 0.22 ms |
| Remove them (the blocks fold away) | median 0.21 ms, p99 0.29 ms, 38 frames to rest |
| Zoom into a folder / out | median 0.30 / 0.23 ms, p99 0.75 / 0.58 ms |
| The list: sort and install 100,000 rows | 41.6 ms |
| The list: first load | 10.7 ms |
| The list: 600 frames of scrolling, main thread per frame | median 4.17 ms, p99 6.61 ms, worst 19.31 ms; at most 10 row views alive |

The list's median scroll frame is at the 4 ms budget and its worst frame is over it. Not tuned further here.

### The list of Largest and Old (measured 2026-12-07)

Since the Files tab merged into the Overview (2026-12-07) the list is the shared SwiftUI tick row, not the AppKit
table above. Every row is one row high, so only the rows in view and 8 above and under them are built, the rest is
room, and a row scrolling in takes the place of one that scrolled out (`LensList`). A lazy stack, tried first, laid
out every row it passed: dragging the scroller to the end of 10,000 rows took 1,883 ms and of 100,000 rows 27,515 ms.

`swift build -c release`, then `oortclean-shots --list-bench`: synthetic reads, nothing read from disk; the list
520 by 300 points in a window that is never shown; each scroll step is 40 points, laid out and drawn. On the server
iMac (M1, 8 cores), load 5 to 9 from other jobs, two runs:

| Rows | First display (ms) | Scroll step median (ms) | p99 (ms) | worst (ms) | Jump to the end (ms) |
|---:|---:|---:|---:|---:|---:|
| 10,000 | 27.3, 30.7 | 2.75, 2.77 | 4.43, 4.86 | 5.83, 6.61 | 14.7, 14.9 |
| 100,000 | 20.5, 20.4 | 2.75, 2.75 | 4.04, 3.95 | 5.39, 5.88 | 13.9, 14.2 |

Not measured: the same on the MacBook, and a real window on screen, where only the scrolled part is drawn again.

In a Tart guest on the MacBook (4 cores, 8 GB, macOS 27.2), the release app, with Documents (1.6 GB) and Movies
(4.2 GB, both by `du`) chosen, `footprint` of the running app:

| State | Physical footprint |
|---|---:|
| Overview, after launch from the saved Map (3 runs) | 46 to 48 MB |
| Files open, simple page, both folders read | 55 MB |
| Files with Details (the list) | 56 MB, peak 60 MB |

Launch to the first Map frame in the same guest, from the saved Map: 217.2, 230.9 and 217.2 ms (3 runs). Both are
under SPEC's targets (70 MB, 300 ms). This guest's home folder is far smaller than the guest of the table above
(84 MB), so the two guest figures are not comparable; the M1 figures are still the ones the targets name. Not
measured: Files on an M1 Mac, and Files with a large real home folder.

## Apps (measured 2026-12-04)

Release builds. `oortclean apps` reads the same report as the tab: every app with its parts, true sizes and
leftovers.

| Where | Apps | Time to list with sizes | Notes |
|---|---:|---|---|
| This MacBook (M5 Pro), no Full Disk Access, load 2.8 to 3.4 | 29 (25.7 GB) | 1.37 s median of 7 (1.32 to 1.58) | Reading the app bundles is most of it: about 2.2 s of kernel time on the scanner's threads, for bundles such as Xcode |
| Tart guest (4 cores, 8 GB, macOS 27.2), Full Disk Access through ssh | 4 (88.9 MB) plus 1 leftover | 0.55 s first run, then 0.05 s (4 runs) | |

Memory of the release app in the same guest (`vmmap --summary`, physical footprint): 41.7 MB with Apps open after
launch (peak 45.1 MB), 45.5 MB after visiting every tab (peak 46.2 MB). Under SPEC's 70 MB.

The grid with 300 synthetic apps, offscreen (`oortclean-shots --apps-bench 300`, 3 runs): placing the tiles in rows
takes 0.004 to 0.006 ms; laying out and drawing the whole grid of 300 tiles at 2x on the CPU takes 44.3 to 44.8 ms
(median of 10). The second figure is a full redraw of every tile into one image, not a frame on screen, where the
tiles are composited and only the visible rows draw. A frame time on a real screen with 300 apps was not measured.

### The Apps page, from the press to the tiles (measured 2026-12-08, night)

`oortclean-shots --apps-page-bench <scan|alone|again|launch> [--tree PATH]` (Sources/oortclean-shots/AppsPageBench.swift)
times the page, not the read: from the press to (a) the first app tile drawn and (b) the full list with its final
sizes drawn, through the app's own models, headless, the window drawn once at 2x before the press. `scan` is Scan
pressed with the Apps page shown (the Overview walks the whole disk and Junk reads its rules at the same time),
`alone` the Apps read alone, `again` a read with this run's read shown, `launch` a launch with the last run's read
then Scan. One run per process. Release builds, before (main with the bench) and after alternated, medians of 5 or
7 runs, on the server iMac (8 cores), 1-minute load 4.6 to 25 (other jobs ran there).

| Case | (a) first tile, before | after | (b) full list, before | after |
|---|---|---|---|---|
| Scan, the iMac's own 10 apps | 2.07 s (1.61 to 2.85) | 0.08 s (0.06 to 0.13) | 2.07 s | 2.09 s (1.73 to 2.54) |
| Scan, 200 generated apps (`mkapps.py`) | 3.06 s (2.98 to 3.21) | 0.39 s (0.34 to 0.40) | 3.06 s | 3.02 s (2.88 to 3.19) |
| The read alone, 200 generated apps | 2.83 s (2.80 to 2.90) | 0.20 s (0.19 to 0.21) | 2.83 s | 2.82 s (2.80 to 2.85) |
| Launch with the last read, then Scan, 200 generated apps | 0.62 s (the page showed nothing before Scan; this is the read again) | 0.17 s, the last read with its age | 0.62 s | 0.64 s |
| A read again with this run's read shown, 200 generated apps | 0.10 s | 0.11 s | 0.10 s | 0.11 s |

Where the wait was: the page showed nothing until the whole read was in. The Apps read did not wait for the whole
disk; it ran beside it from the press, and that disk walk made it about 0.2 to 0.3 s slower. The read itself was
about 2 s of walking folders on a first read of a process (0.1 to 0.3 s with sizes kept). Reading Info.plists took
0.002 to 0.05 s, signatures 0.02 s for 10 real apps, Spotlight's last-opened dates 0.02 s (10 apps) to 0.12 s (200),
all after the tiles or beside them. Icons cost 0.03 to 0.07 s for every app when the system's icon cache held them,
and 8.1 s for 200 generated bundles the first time it did not (40 ms each, on the main thread). Drawing the first
frame of 200 tiles took 0.16 to 0.32 s on the main thread, the longest stall measured.

What changed: the read tells what it found as it goes (`AppsReader.Progress`): the apps from their Info.plists
first, signatures after, then each app's true size once every part of it is sized. The page lists the apps by name
at once and fills in each final size (docs/DESIGN.md section 8, "Apps, the first read of a run"). The full list takes
as long as before: the walk is the same. The last read is saved beside Junk's and shown at launch with its age
(SPEC section 2). Two reads asked at once read once.

Not measured: the owner's MacBook (no builds or benches there tonight), the M1 server (load 60 to 75), a frame on a
real screen, and icons on a Mac whose icon cache is cold for real apps.

### The Apps read, round 2 (measured 2026-12-07, night)

`oortclean bench --only apps` (Benchmarks/speed/README.md): the tab's whole read, first in a new process, then again,
then again with the folder sizes kept between reads. Release builds; before and after alternated, same machine.

| Where | Before | After, every folder walked | After, sizes kept |
|---|---|---|---|
| A second Mac (M1 Max, 10 cores), its own app folders: 9 apps, 5.2 GB, 4 leftovers, load 28 to 41 | 0.92 to 1.19 s (5 runs, after a first cold read of 3.32 s) | 0.63 to 0.93 s | 0.12 s (0.11 to 0.31) |
| The same Mac, 200 generated apps (`mkapps.py`, 590,000 entries) on its data volume, load 28 to 33 | 1.13 to 1.43 s (3 runs) | 1.00 to 1.13 s | 0.11 s (0.11 to 0.26) |
| The same tree on a disk image mounted fresh before each run (cold first read), load 11 to 27 | first read 3.98 to 4.33 s, again 3.28 to 4.04 s | first read 4.19 to 4.23 s, again 4.22 to 4.34 s (slower: the image serves one walk at a time) | not possible: no event history on the image |
| This MacBook (M5 Pro), 37 apps, 27.5 GB, load 6 to 7 | 2.31 to 2.65 s (3 runs) | not measured under the same load | not measured under the same load |

Where the time went before, on this MacBook: 1.47 s walking each app and part one after another (two threads each),
0.70 s finding leftovers (listing about 83,000 names in one Library folder and compiling the identifier pattern
again for each name), 0.16 s reading `Info.plist` files and signatures.

What changed: every path is walked side by side (four walks of two threads), the leftovers are looked for during the
walks, names are checked on their bytes before they become strings, the pattern is compiled once, bundles are read
side by side. And a folder's size is kept from the last read (`AppSizeCache`, in the app's support folder) when the
file-system event history shows no change at or inside it since then, the folder is the same inode, and nothing
outside it can change its figure (no hard link with a name outside, no large file sharing blocks); else it is walked.

The floor without kept sizes is the walk itself: the kernel's directory reads (`getattrlistbulk`), which several
walks side by side shorten only a little, and on a disk image not at all. The first read after a launch uses the kept
sizes too, after a replay of the history since the last read (10 to 20 ms for minutes, about 1 s for a large
history; 3 s at most, then every folder is walked). Equality: the reports of the old and new read were identical on
both Macs' app folders and on the generated tree (`--dump`), and the tests compare every size with a walk of that
path alone.

## The journal of cleans (measured 2026-12-07)

The journal (SPEC section 10) writes one line per item as it ends, one more when a held item is freed or put back,
and an end line with a sync. Measured on the M1 Max server, loaded by other builds (load average 8 to 13), with the
removal engine in a temporary folder (`Tests/OortCleanCoreTests/JournalBenchTests.swift`, run by hand): a clean that
frees N folders of one 4 KB file each, journal off and on, alternated.

| Items | Journal off | Journal on | Journal written |
|---:|---|---|---:|
| 1,000 | 4.42 s, 4.52 s | 4.73 s, 4.63 s | 341,099 bytes |
| 10,000 | 321.60 s, 311.29 s | 336.91 s, 315.26 s | 3,467,101 bytes |

The journal adds about 3 to 5 percent, inside the noise of a loaded machine, and about 347 bytes an item. A clean of
10,000 items is slow with the journal or without it: the engine writes the whole receipt again after every item it
moves, so ten times the items took about seventy times as long (about 4.5 s for 1,000, about 316 s for 10,000). That is not
the journal's cost; the receipt's log fixed it (below).

What it weighs (`scripts/budgets.sh`, against `main` at 1d1a0ae): the app on disk 6,316,032 to 6,369,280 bytes, the
download 3,075,633 to 3,104,193 bytes (against b30894b, before the smaller icon: 6,639,616 to 6,692,864 and
3,449,462 to 3,475,383). A first version with Codable lines and the reader in the app added 59,058
bytes to the download and passed the 3,500,000 limit; the app now makes its lines with JSONSerialization and only
`oortclean mcp` carries the reader.

```sh
D=$(mktemp -d /tmp/oc-journal.XXXX)
OORTCLEAN_JOURNAL_BENCH=$D OORTCLEAN_JOURNAL_BENCH_ITEMS=1000 swift test --filter JournalByHand/benchmark
OORTCLEAN_JOURNAL_SCENARIO=$D swift test --filter JournalByHand/scenario     # freed, put back, skipped, failed, held
OORTCLEAN_JOURNAL_KILL=$D swift test --filter JournalByHand/killedMidway     # SIGKILL while checking item 301
.build/debug/oortclean mcp --home $D/home                                       # then call the journal tool
rm -rf $D
```

## The receipt's log (measured 2026-12-07)

Each clean's receipt is now `receipt.json`, written once, and `receipt.log`, lines appended as the clean goes: an
intent before an item moves and its outcome after (SPEC section 3, rule 8; `ReceiptLog.swift`). So the cost per item
no longer grows with the items before it. Same benchmark as the journal's above (`JournalByHand/benchmark`, a clean
that frees N folders of one 4 KB file each, journal off and on, alternated), on the M1 Max server, loaded by other
builds. The 10,000 before is one run with the journal on, read from its journal's start and end lines (the other three
runs were stopped, to give the disk back).

| Items | Before (`main` at d2ee36d) | After |
|---:|---|---|
| 1,000 | 7.15 s, 7.06 s, 5.59 s, 5.56 s (load 30 to 45) | 2.73 s, 2.33 s, 1.70 s, 1.81 s (load 14 to 16) |
| 10,000 | 324.2 s (load 7 to 10 where read) | 18.74 s, 17.41 s, 18.78 s, 17.43 s (load 11 to 15) |

A first version synced the intent of every item before its move: 2.28 to 2.87 s for 1,000 items, but 35.6 to 48.2 s
for 10,000 (load 9 to 27 where read, the before run going at the same time). A profile of that run put about 30 % of the
clean in that sync, and about 8 % in two calls to the file events service that the check of every moved folder
made (`Scanner.scan`, for an index it then dropped). Now a clean names up to 32 items ahead with one sync, each item
is still checked just before its own move, and a scan that keeps no index makes neither call.

What a sync costs here, per 401-byte line appended to a file in a temporary folder (2,000 lines; 200 for the full
flush): no sync 0.008 ms, `fsync` 0.039 ms, `F_BARRIERFSYNC` 0.256 ms, `F_FULLFSYNC` 5.1 ms. The engine syncs the
intents with `F_BARRIERFSYNC`, the drive's write barrier: the lines reach the disk before the renames that follow
them, which is the order a power loss must not break; a full flush per item would add about 51 s to 10,000 items.
The first sync of a clean's log is a full flush, once.

Since a review of this change (2026-12-07), a free also writes to the log: `freeing` for up to 32 items with one
barrier before their deletes start, and `gone` (or `held`, when a delete failed; since a re-check, `notDeleted`) after each. On the server iMac, with
other jobs on it (load 3 to 13 while measured, so these are noisy), the same benchmark before (`main` at 0662233) and
after:

| Items | Before | After |
|---:|---|---|
| 1,000 | 1.98 s, 2.03 s, 1.88 s, 1.95 s | 1.94 s, 2.13 s, 2.05 s, 2.21 s |
| 10,000 | 19.19 s, 20.15 s, 21.96 s, 38.31 s | 37.82 s, 20.71 s, 19.35 s, 20.41 s |

The one run near 38 s on each side came while other jobs were loading the disk. After the re-check a delete also
renames each item to its second name first (one rename per item, no sync). Same benchmark on the server iMac,
before (`main` at 5cbc18b) and after, four runs each (journal off, on, off, on):

| Items | Before | After |
|---:|---|---|
| 1,000 | 1.57 s, 1.71 s, 1.57 s, 1.63 s (load 10 to 12) | 1.71 s, 1.74 s, 1.69 s, 1.74 s (load 14 to 16); again 1.69 s, 1.71 s, 1.65 s, 1.74 s (load 5) |
| 10,000 | 16.44 s, 17.27 s, 16.44 s, 18.52 s (load 5 to 10) | 17.50 s, 18.10 s, 17.55 s, 18.08 s (load 5 to 14) |

About 5 % slower at 1,000 items and within the spread at 10,000. Reading a receipt now goes a line at
a time from 1 MB reads instead of the whole file at once.

A kill test checks it against the files (`Tests/OortCleanCoreTests/KillRecoveryTests.swift`, by hand): a child
process runs a clean of 40 items (folders and files) in a temporary folder and is killed (SIGKILL) at one step of one
item, or at a random instant; then a new engine on the same folder runs recovery, the test checks every item is in
its place or held and listed, nothing held is unlisted, and nothing freed was unlisted, and it puts every held clean
back whole (even runs) or frees it (odd runs). On 2026-12-07, 32 runs for each of 14 kinds (a step of one item:
before its check, before the intents are written, between intent and rename, after the rename, between the check of
the moved item and its outcome, after the outcome, while freeing; three of them in a clean that holds; two in a
put-back; and a random instant in a clean that frees and in one that holds): 448 runs, 440 killed (8 random instants
came after the clean ended), 0 failed. With the intent written after the rename, as before this change, the test
fails at once ("held but not listed").

A review then found that this test passed with recovery turned into a no-op: its checks read each receipt through a
reader that closes open moves by itself, and no kind swapped an item. Since then it also reads each raw log after
recovery (no move or delete may be left open), and has five more kinds: killed after the deletes are named, killed
inside a folder's delete (its contents gone, the folder not), and three swaps (after the intent, an app puts another
object in the item's place; killed after the rename with the place free, killed after the rename with a third object
in the place, or the engine finds the swap itself and the kill lands at the next item). The swapped-in object must be
back at its place or held and marked in the raw log, and never freed by the free that follows. On 2026-12-07, on the
server iMac, 24 runs for each of 19 kinds: 456 runs, 447 killed, 0 failed. With recovery turned off, 50 of 57 runs
(3 a kind) failed; with the free of a swapped object allowed again, every swap run that frees after recovery failed;
with no `freeing` line, all 10 runs killed inside a folder's delete failed ("held as 0 but not the same item").

A re-check of that change found that recovery deleted an item whose delete never started (killed after the deletes
were named), also one the person had since put on the keep list. Since then a delete begins with a rename to the
item's second name, and only an item under that name is finished (`ReceiptLog.swift`). Folders in the test hold two
files, and four kinds were added: killed after the rename to the second name, inside a delete (one entry gone), after a
delete that could not finish (a locked file in one folder, mode `freeLocked`), and `deletingSwap` (another object under
the second name, then killed). The locked item must never be listed as held or put back, and the object swapped under
the second name must be held and marked, never freed. On 2026-12-07, on the server iMac, 20 runs for each of 23 kinds: 460 runs, 451
killed (9 random instants came after the clean ended), 0 failed. With a failed delete closed as `held` again, all 4
runs of the locked kind failed; with recovery's identity check removed, all 4 `deletingSwap` runs failed.

A third review found that this test still passed with a failed delete always renamed back to its held name: the
locked kind was killed right after the failed delete, before the engine put the hollow folder back, and the check
compared one file of each folder. Since then every item is compared whole (every file of a folder, by name and bytes),
and two kinds were added: killed after an item is closed while freeing with a locked item, and a clean with a locked
item that is not killed. A locked item is allowed to be held only while its delete has not begun. On 2026-12-07, on
the server iMac, 17 runs for each of 25 kinds: 425 runs, 391 killed (17 runs of the kind not killed, and 17 random
instants came after the clean ended), 0 failed. With a failed delete always renamed back, all 20 runs of the kind not
killed and 17 of 20 runs killed after an item is closed failed ("changed in place"), and the kind killed right after
the failed delete still passed, as before.

That change writes one `format` line each time a log is opened. Same benchmark on the server iMac, before (`main` at
16ebc95) and after, four runs each (journal off, on, off, on):

| Items | Before | After |
|---:|---|---|
| 1,000 | 1.79 s, 1.82 s, 1.77 s, 1.91 s (load 9 to 10) | 1.83 s, 1.84 s, 1.75 s, 1.83 s (load 9) |
| 10,000 | 18.74 s, 18.65 s, 18.23 s, 19.72 s (load 5 to 9) | 18.57 s, 18.27 s, 17.57 s, 19.40 s (load 4 to 5) |

Within the spread on both sides.

```sh
D=$(mktemp -d /tmp/oc-kill.XXXX)
OORTCLEAN_KILL_TEST=$D OORTCLEAN_KILL_PER_KIND=20 swift test --filter KillRecoveryByHand/killAtEveryStep
cat $D/kill-results.txt; chflags -R 0 $D; rm -rf $D
```

## The scan's motion (measured 2026-12-08)

`oortclean-shots --scan-bench <junk|full> [--runs N]` (Sources/oortclean-shots/ScanBench.swift) times the person's
Scan through the app's own models, headless, with the Map rebuilt whenever its inputs change, as the window does.
`junk` is Junk's read alone, `full` the Overview's walk of the whole disk with Junk beside it. Release builds, before
(main with the bench) and after alternated in one session, on the server iMac (8 cores), its own home folder, 1-minute
load 1.8 to 3.4. Medians, with the range.

| Case | Wall, before | after | CPU, before | after | Map rebuilds, before | after |
|---|---|---|---|---|---|---|
| Junk alone, 5 runs | 5.22 s (4.72 to 8.29) | 5.02 s (4.74 to 8.42) | 3.77 s (3.59 to 4.99) | 3.74 s (3.66 to 5.16) | 2 | 5 (4 to 5) |
| Full scan, 3 runs | 14.06 s (14.03 to 14.14) | 13.90 s (13.80 to 14.19) | 32.20 s (31.94 to 32.35) | 30.56 s (30.39 to 30.90) | 139 (138 to 139) | 87 (85 to 87) |

The scan is not slower. The main thread's longest stall stayed 1 to 4 ms, and the CPU used in the two seconds after
the last result stayed 0.08 to 0.10 s in both: nothing runs after the scan ends. Junk's found figure was the same in
every run of both builds.

What changed: Junk's rules reach the page as each is read (`Matcher.report(onEvent:)`), through a feed that hands
over at most six times a second (`ThrottledFeed`, `JunkModel.feedInterval`), and the line naming the rule at most
twice a second. The walk's sizes reach the page six times a second (`OverviewSession.pageInterval`) instead of ten,
so a full scan rebuilds the Map about a third less often. A rebuild is bounded by the tree's size, as before.

### With the progress indicator (measured 2026-12-08)

The same bench, release builds, before (scan-motion at 3209ccc) and after (the indicator) alternated in one session on
the server iMac, its own home folder, 1-minute load 2.8 to 8.2 (other jobs ran before it). Junk: 3 rounds of 2 runs per
build. Full scan: 2 rounds of 2 runs. Medians, with the range.

| Case | Wall, before | after | CPU, before | after | Map rebuilds, before | after |
|---|---|---|---|---|---|---|
| Junk alone, 6 runs | 2.95 s (2.93 to 3.46) | 2.95 s (2.92 to 3.02) | 2.81 s (2.76 to 3.39) | 2.78 s (2.75 to 2.79) | 4 (4 to 5) | 4 (4 to 5) |
| Full scan, 4 runs | 13.54 s (13.44 to 13.58) | 13.65 s (13.48 to 13.73) | 27.87 s (27.78 to 28.12) | 28.22 s (27.98 to 28.33) | 83.5 (83 to 85) | 84.5 (84 to 85) |

Junk is not slower. The full scan's medians are 0.11 s and 0.35 s of CPU higher, inside the overlap of the two ranges
over four runs each: no difference this bench can tell apart from its noise, and not proven to be none. The main
thread's longest stall stayed 3 to 4 ms and the CPU in the two seconds after the last result 0.08 to 0.13 s in both:
nothing runs after the scan ends. Junk's found and can-go figures were the same in every run of both builds.

What the indicator adds while a scan runs: the counts ride on the hand-overs that were already there (a rule's count
with its group, the walk's bytes with its sizes), so no new hand-over to the main thread for Junk and the Overview.
A read of the apps behind a grid already shown now tells the page how far it is in fiftieths, at most about 50 times a
read; the first read of a run already told it every app. The bench is headless: it does not draw the bar, so the
bar's own drawing (one 240 by 4 pt view on a timeline that runs about 0.3 s after each hand-over) is not in these
figures.

## Not measured

- SwiftUI's cost per update, and the app's peak memory during a first-ever scan.
- Frame pacing at 120 Hz on real hardware: the iMac's display is 60 Hz.
- A true cold cache on this Mac's own disk.
- A full home folder with Full Disk Access (Documents, Containers and the rest are not entered without it).
- Other Macs, and Intel Macs.
- The Apps grid's frame time on a real screen, and the Apps tab on an M1 Mac.
- How long the event history goes back. If it is shorter than the time since the last launch, the app scans in full.

## Against other tools in a 4-core virtual machine (measured 2026-12-05)

A Tart guest on the MacBook Pro M5 Pro, 4 virtual cores of one kind, 8 GB, macOS 27.2, warm cache, `main` at
e6b99ac, release build. Whole commands under `/usr/bin/time -l`, 7 interleaved rounds after a warm-up, median
(range). Package tree: 912,906 entries, the same shape as above. Home folder: about 1.18 million entries.

| Tree | dua 3.1.0 (8 threads) | oortclean, default (4 threads here) | oortclean `--threads 8` |
|---|---|---|---|
| Package tree | 2.23 s (2.14 to 3.28), 7.2 s CPU, 12.7 MB | 3.05 s (2.92 to 3.57), 5.9 s, 18.7 MB | 2.30 s (2.13 to 2.46), 6.9 s, 19.2 MB |
| Home folder | 3.33 s (3.17 to 7.18), 10.9 s, 21.5 MB | 4.63 s (4.12 to 5.75), 8.5 s, 24.6 MB | 3.09 s (3.05 to 3.49), 9.5 s, 24.5 MB |

On 4 cores of one kind the default rule gives 4 threads, and dua is 37 to 39 % faster. With 8 threads the scan
ties dua on the package tree and is 7 % faster on the home folder, with less CPU. On the host 8 threads were
slower than 6 (Threads, above). Not measured: other virtual machines, and Macs with 4 performance cores. Whether
the default should rise on such machines is open.

The app in the same guest, whole Data volume, folder-by-folder access with all three folders refused, 8 runs
each: first Map frame 0.26 s after `open` from the saved Map, 0.30 s on a first-ever scan; a first-ever Overview
done after 7.30 s (6.44 to 8.15); a fresh Overview 0.31 s after `open` on a later launch; Junk's figure in the
sidebar after 3.1 to 3.8 s; footprint with the Map on screen 62 MB, peak 63.5 MB. The Release app zipped
(`ditto -c -k`) is 2,420,612 B.

## Budgets (set 2026-12-05)

The owner's rule for new features: the app stays snappy, light and small. The limits are in one data file,
`scripts/budgets.tsv`, so a change to a limit is a visible diff. `scripts/budgets.sh` checks the release build and
fails when one is passed; `Tests/OortCleanCoreTests/BudgetsTests.swift` fails `swift test` when a source names a
forbidden API. Every pull request that adds a feature runs the script and states the numbers in its description.

| Budget | Limit | Today | Checked by |
|---|---:|---:|---|
| Download (DMG) | 3,500,000 bytes | LZMA since 2026-12-09: 2,836,523 bytes unsigned with Sparkle trimmed (the same app with zlib level 9: 3,809,847 unsigned, 3,872,795 signed and stapled); before LZMA, 3,808,669 bytes unsigned with Sparkle trimmed and 3,461,197 without it (2026-12-09, `main` at a37ff2b); 3,024,560 bytes unsigned with the app's icon halved (2026-12-07; 3,449,484 bytes the same build with the icon before it); 3,351,197 bytes unsigned with the app's icon (2026-12-07; 2,442,679 bytes before it, `main` at e6b6db4); 2,253,462 bytes unsigned with the menu bar part and stripped binaries (2026-12-05, `menu-agent` branch); 2,898,798 bytes unsigned from `main` at 4cf3284; the signed, notarised build 30 DMG: 2,667,034 bytes | the script, anywhere |
| App on disk | 11,000,000 bytes | 7,992 KB with Sparkle trimmed, 6,976 KB without it (2026-12-09, `main` at a37ff2b); 6,084 KB (6,230,016 bytes) with the app's icon halved (2026-12-07); 6,284 KB (6,434,816 bytes) with the app's icon (2026-12-07; 5,400 KB before it); 4,952 KB (5,070,848 bytes) with the menu bar part, Release binaries stripped (2026-12-05; 10,984 KB unstripped). The symbols stay in the dSYMs beside the build | the script, anywhere |
| Executables in the bundle, outside the menu bar part | 4 (1 until 2026-12-09) | 4: the app, Sparkle's framework, its `Autoupdate` and its `Updater.app` | the script, anywhere |
| Persistent privileged parts: a bundled or registered daemon (`SMAppService.daemon`), a helper for `SMJobBless`, a job submitted to launchd, a system extension | 0 | 0 | the script (bundle, imports, strings) and the source test |
| Elevation: an administrator's dialog by any route (`NSAppleScript`, `osascript`, the admin clause in any spelling, Authorization Services, `security execute-with-privileges`, `authopen`, `sudo`), and code found by name (`dlopen`, `dlsym`, `NSClassFromString`) | only in the one `elevation-file` of `scripts/budgets.tsv`, whose SHA-256 is pinned there: any change to it fails until the pin changes too. In it: exactly 3 script lines, each a private constant of a fixed shape; no backslash, no joining or formatting in its code; nothing that puts a privileged part in place. The app binary may hold only the 5 `allow-elevation` entries, the menu bar part none | Tune up's file (2026-12-05): 3 lines, run with NSAppleScript in the app; `_OBJC_CLASS_$_NSAppleScript`, its two error keys, `do shell script` and `with administrator privileges` in the binary, no `osascript` | the script and the source test; `--self-test` plants every bypass two reviews found and must catch each. A tripwire for mistakes and a forcing function for review, not proof against deliberate evasion |
| Login or background items | at most 1, and only behind a switch the person turns on (an `allow-source` line names the one file that may use `SMAppService`) | 1, the menu bar part (`docs/MENU-BAR.md`), registered only from Settings | the script and the source test; `--self-test` plants a second one and must fail |
| The menu bar part: on disk, executables, an accessory app, no SwiftUI, scan engine or rules in its binary | 1,000,000 bytes, 1 | 328 KB (335,872 bytes), 1, with its icon and its drawn panel (2026-12-07; 228 KB with the icon alone, 204 KB before both) | the script, anywhere; `--self-test` removes its `LSUIElement` and must fail |
| The menu bar part, panel closed, over 60 s after 10 s: memory, CPU, wakeups | 15 MB, 0.05 % of one core, 0.5 per s | free space in the bar: 11.8 MB, 0.0041 %, 0.063 per s; icon only: 11.3 MB, 0.0043 %, 0.063 per s, with the drawn panel (M1 Max server, loaded by other builds, 2026-12-07; the menu before it, same day and machine: 12.6 MB, 0.0032 %, 0.109 per s and 12.2 MB, 0.0023 %, 0.063 per s) | `--agent`, anywhere: its own `--measure-usage` flag, `proc_pid_rusage` |
| Entitlements | 0 | 0 | the script, anywhere |
| New prompts at first launch: Info.plist usage keys, notification, Automation, Accessibility, screen, camera, location, contacts, calendars, photos | none | none | the script and the source test |
| Network use beyond SPEC section 7 (the browser opens oort's page, and Sparkle checks the update feed) | none in oort clean's own code | none in the app's own code: no socket, URL session, Network framework or web view; the only URLs in its sources are `https://oortdrive.com/?from=oortclean` and the source's page, `https://github.com/matyasrathonyi/oort-clean`, each opened in the browser. The update check is Sparkle's, in its own framework, to `https://oortclean.com/appcast.xml` (SPEC section 7, "Updates") | the script and the source test |
| The updater: one embedded framework, Sparkle at the pinned version, trimmed; its Info.plist settings | Sparkle 2.10.1 only; no XPC services, headers or localisations beyond Base and en; arm64 only; the `require-plist` values (feed, checks once a day, no system profile, no install without a press, signed feed and update) | as required | the script (`embed`, `require-plist`), the source test (pin and settings in `project.yml`); `--self-test` plants XPC services, a localisation, a second framework and the system profile turned on, and must catch each |
| Memory with the window open and the Map shown | 70 MB | not measured by the script yet; 66 MB on the server iMac (2026-12-04) and 62 MB in a Tart guest (2026-12-05), above | `--runtime`, in a guest or on the iMac only |
| Launch to the first Map frame, from the saved Map | 300 ms, and no launch mark before it beyond the six listed | not measured by the script yet; 270 ms on the server iMac (2026-12-04), above | `--runtime`, in a guest or on the iMac only |

The app's icon costs 471,695 bytes in the app and 17,020 bytes in the menu bar part (2026-12-07; 876,571 and 21,218
when it came in). Most of it is the 1024 px image, 411,658 bytes, because film grain does not compress. Two changes
halved it without a visible loss. The tile's grain is one strip 128 px wide laid side by side, in steps of 3 of 255,
so the PNG stores each row's grain once. Each PNG is the smallest of Pillow's and one per row filter. The blue mark's
grain is unchanged. Grain at half resolution was smaller too, but it showed as mottling on the tile at 256 pt.
Dropping the grain from the 128 and 256 px images showed at 128 pt on a Retina screen. So neither is used. The icon
has one image per pixel size and no 512 px image (macOS scales the 1024 for it as faithfully as the script's own
512). A palette PNG of the 1024 was 73 KB but posterised the shadow and the slice, so it was not used either.
`scripts/budgets.sh` checks that the built app and its menu
bar part name their icon and hold it (`icons/README.md`, "The app's icon").

The static checks run anywhere and open no window (about 6 s on the MacBook with the app built):

```sh
scripts/budgets.sh                                   # builds the released app, then checks it
scripts/budgets.sh --app "build/DD/Build/Products/Release/oort clean.app" [--dmg <signed DMG>]
scripts/budgets.sh --self-test --app "<app>"         # plants a daemon, a login item, a helper tool, a prompt key,
                                                     # forbidden words and a URL in copies; each must be caught
scripts/budgets.sh --agent --app "<app>"             # the menu bar part's memory, CPU and wakeups, 70 s, menu
                                                     # closed; a status item, no window, no prompt
```

The running app's figures need a window, so they are measured only in a VM guest or on the server iMac, never on a
development Mac. Launch the app once and let its first scan finish (so a saved Map exists), quit it, then:

```sh
scripts/budgets.sh --runtime --app "/Applications/oort clean.app" [--settle 20]
```

It opens the app, reads the app's own log line `first map frame: ... ms after process start` (category `launch`),
fails on a launch mark before that frame which `budgets.tsv` does not list, waits `--settle` seconds, reads
`footprint` of the app with the Map shown, and quits it.
