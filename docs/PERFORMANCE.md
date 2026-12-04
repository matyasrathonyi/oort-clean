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
| Change on disk while the app runs | not seen until the next scan | the first change after a quiet spell at once (the test sees it in under 0.1 s), then at most every 3 s |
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
| Threads | 4 stays best. On the generated tree: 2 threads 1.65 s, 3 1.27 s, 4 1.10 s, 6 1.06 s, 8 1.18 s, 12 1.11 s; kernel time grows with every thread (4.3 s at 4, 12.7 s at 12). On home and the whole volume 6 threads tied with 4 and used 1.3 to 1.5 times the kernel time; 3 threads were 6 to 34 % slower [M] |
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

## Design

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
  one, then the fresh one, then changes while the app runs (a file-system event stream in the app's own process,
  no helper, no daemon).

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

## Not measured

- SwiftUI's cost per update, and the app's peak memory during a first-ever scan.
- Frame pacing at 120 Hz on real hardware: the iMac's display is 60 Hz.
- A true cold cache on this Mac's own disk.
- A full home folder with Full Disk Access (Documents, Containers and the rest are not entered without it).
- Other Macs, and Intel Macs.
- The Apps grid's frame time on a real screen, and the Apps tab on an M1 Mac.
- How long the event history goes back. If it is shorter than the time since the last launch, the app scans in full.
