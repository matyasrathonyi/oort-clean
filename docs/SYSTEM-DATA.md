# System Data by cause

Written 2026-12-05. What oort clean names inside "System Data", how each part is measured, and what it does not
measure. The rules are in `docs/SPEC.md` section 2, "System Data by cause". The code is in
`Sources/OortCleanCore/SystemData/`.

## What System Data is

Apple: "The category named System Data (or Other) is a general category that measures the storage space used by all
Apple and third-party files that don't belong to any more specific category." ([Free up storage space on
Mac](https://support.apple.com/en-us/102624), read 2026-12-05.) And: "You can't manage the contents of this category.
The contents are managed by macOS, and the category varies in size depending on the current state of your Mac."
([Change Storage settings on Mac](https://support.apple.com/guide/mac-help/change-storage-settings-mchl3d437fbc/mac),
read 2026-12-05.)

Storage settings works its figure out privately. No public call returns it, so oort clean never claims to match it.
It does the same arithmetic in the open:

    used space of the volume = your files + apps + the causes + other app and system files + unexplained

- **Used space**: the volume's own figure (`ATTR_VOL_SPACEUSED`, `getattrlist(2)`), for the volume that holds the
  home folder.
- **Your files**: the visible folders of the home folder, its loose files, and the Trash.
- **Apps**: `/Applications` and `~/Applications`, without the macOS installers, which are a cause.
- **The causes**: below. Each is measured from the Overview's own scan of the volume.
- **Other app and system files**: named by the scan and in no cause.
- **Unexplained** (the report's field): used space the scan could not name. It holds the places the scan did not look
  at (each named, with the access it would need), the space local snapshots hold, and the file system's own
  bookkeeping. The app names it for what the person can do (the owner, 2026-12-07; it replaces "Not visible to this
  scan" and "Not explained"): "Only macOS can read", a plain part of "macOS and system", when Full Disk Access is on
  or no place needs it; "Needs Full Disk Access", hatched, while places that need it were not looked at
  (`SystemDataReport.needsFullDiskAccess`). The scan cannot size what Full Disk Access would open apart from what
  only an administrator reads, as it read neither, so without access the whole part carries the hatched name.

What the report calls System Data is the used space minus your files and apps. The parts add up to the volume's used
space to the byte (`SystemDataTests.thePartsAddUpToTheVolumesUsedSpace`); when the scan named more than the volume
reports used, the report says so and the unexplained part is zero.

Beside the figures, never added to them:

- **Purgeable**: the volume's available capacity for important usage minus its available capacity. Apple's header
  `NSURL.h` describes the first as "The volume's available capacity in bytes for storing important resources,
  including space expected to be cleared by purging non-essential and cached resources." macOS already counts this as
  free, so it is inside the figures above, not more.
- **macOS's own volumes**: the rest of the container in use (the system volume, its preboot, recovery and VM
  volumes). Swap lives on the VM volume; `sysctl vm.swapusage` gives what is in use.

## Sizes

Every size follows `docs/SPEC.md` section 4: allocated bytes, a hard link and a clone once, a file of 16 MB or more
that may share blocks (a copied virtual machine disk) by its private size. A sparse disk image counts what it
allocates, not its nominal size. When a cause's folder holds another cause's folder, the inner one is counted once,
in the inner cause (Docker's container is a virtual machine, not app data in containers).

## The causes

"Needs" is the access without which the cause, or part of it, is not measured. The report never opens a folder
itself: it reads the scan's sizes, and the scan enters a guarded place only with the access it already has
(`docs/SPEC.md` section 8). So naming a cause raises no prompt.

| Cause | Places measured | Needs | macOS gives it back | Safe action |
|---|---|---|---|---|
| Local snapshots | listed by `tmutil listlocalsnapshots /` and `diskutil apfs listSnapshots -plist <volume>`; counted, never sized; while one is listed, says up to how much of your large files' blocks a snapshot also holds (`yourFilesBlocksUpTo`, 2026-12-05) | no app can read the size | yes, as they age or when space is needed | nothing to do |
| macOS updates and installers | `/System/Library/AssetsV2/com_apple_MobileAsset_MacSoftwareUpdate*` and `..._MacSplatSoftwareUpdate*`, `/Library/Updates`, `/macOS Install Data`, `/Applications/Install macOS*.app` | none | a staged update, yes; an installer app, no | Software Update in System Settings |
| Sleep image | `/private/var/vm` | none | no | nothing to do |
| Caches and logs | `~/Library/Caches`, `~/Library/Logs`, `/Library/Caches`, `/Library/Logs`, `/private/var/log` | an administrator for parts | partly | Junk |
| Xcode and simulators | `~/Library/Developer`, `/Library/Developer/CoreSimulator`, `/System/Library/AssetsV2/*SimulatorRuntime*` | none | no | Junk |
| Virtual machines and containers | `~/Library/Containers/com.docker.docker`, `~/Library/Containers/com.utmapp.UTM`, `~/Parallels`, `~/.tart`, `~/Library/Group Containers/HUAQ24HBR6.dev.orbstack` | Full Disk Access for Docker, UTM and OrbStack | no | delete it in the app that made it |
| iPhone and iPad backups | `~/Library/Application Support/MobileSync/Backup`, `~/Library/iTunes/*Software Updates` | Full Disk Access, not confirmed | no | Finder, the device, Manage Backups |
| Mail | `~/Library/Mail`, `~/Library/Containers/com.apple.mail` | Full Disk Access | no | Mail |
| Messages | `~/Library/Messages` | Full Disk Access | only with "Keep messages" set | Messages |
| Spotlight index | `/.Spotlight-V100` on the data volume, `/private/var/db/Spotlight-V100`, `~/Library/Metadata/CoreSpotlight` | an administrator; Full Disk Access for the last | macOS manages it | nothing to do |
| App data in containers | `~/Library/Containers`, `~/Library/Group Containers` | Full Disk Access | no | Apps (leftovers) |
| App support files | `~/Library/Application Support`, `/Library/Application Support` | Full Disk Access for parts | no | Apps (leftovers) |
| Tool data in hidden folders | the folders of the home folder whose names start with a dot, except the Trash | none | no | Junk (package caches) |

Storage settings shows some of these in a category of its own, and the report says so: Mail and Messages in theirs,
backups in iOS Files, part of Xcode's data in Developer, installed apps' containers and support files in
Applications.

## Public sources, read 2026-12-05

- Local snapshots. [About Time Machine local
  snapshots](https://support.apple.com/en-us/102154): "Time Machine saves one snapshot of your startup disk
  approximately every hour, and keeps it for 24 hours." "Your Mac counts the space used by snapshots as available
  storage." "Time Machine automatically deletes snapshots as they age or as space is needed for other things".
  `man tmutil` (macOS 27.2): "listlocalsnapshots mount_point List local Time Machine snapshots of the specified
  volume." `man diskutil`: listSnapshots shows "all APFS Snapshots currently associated with the given APFS Volume,
  each with information such as its Snapshot UUID, Snapshot Name, numeric XID identifier"; "If -plist is specified,
  then a property list will be emitted". Neither gives a size.
- Staged updates and caches. [Optimize storage space on your
  Mac](https://support.apple.com/guide/mac-help/optimize-storage-space-sysp4ee93ca4/mac): "When space is needed on
  your Mac, macOS also clears caches and logs that are safe to delete, including temporary database files,
  interrupted downloads, staged macOS and app updates, Safari website data, and more."
- Sleep image. `man pmset` (macOS 27.2): with `hibernatemode` 3, the default on portables, "The system will store a
  copy of memory to persistent storage (the disk)". The file name `/private/var/vm/sleepimage` is from this Mac, not
  from a document.
- Device backups. [Locate and manage backups of your iPhone, iPad, and iPod
  touch](https://support.apple.com/en-us/HT204215): the folder `~/Library/Application Support/MobileSync/Backup/`, and
  "Click the General tab, then click Manage Backups."
- Messages. [Change General settings in Messages on
  Mac](https://support.apple.com/guide/messages/change-general-settings-in-messages-on-mac-icht20001/mac): "Keep
  messages: Choose how long to keep message conversations in your account."
- Docker. [FAQs for Docker Desktop for
  Mac](https://docs.docker.com/desktop/troubleshoot-and-support/faqs/macfaqs/): the disk image `Docker.raw` in
  `~/Library/Containers/com.docker.docker/Data/vms/0/data`, and "other tools might display space usage of the file
  in terms of the maximum file size, and not the actual file size."
- Parallels Desktop. [Set Where Virtual Machines Are
  Stored](https://docs.parallels.com/landing/pdfm-ug/parallels-desktop-for-mac-26-users-guide/advanced-topics/working-with-virtual-machines/about-virtual-machines/set-where-virtual-machines-are-stored):
  "By default, Parallels Desktop stores virtual machines in ~/Parallels."
- Tart. [Frequently Asked Questions](https://tart.run/faq/): "Tart stores all its files in ~/.tart/ directory."
- OrbStack. [Frequently asked questions](https://docs.orbstack.dev/faq): "The default location for actual data
  storage is ~/Library/Group Containers/HUAQ24HBR6.dev.orbstack/data", a sparse file that "only takes as much space as
  you use".
- UTM. Its documentation names no default folder. `~/Library/Containers/com.utmapp.UTM` is from a user report in
  UTM's issue tracker and is not confirmed.
- Spotlight. [Prevent Spotlight searches in specific folders or disks on
  Mac](https://support.apple.com/guide/mac-help/prevent-spotlight-searches-specific-folders-mchl1bb43b84/mac) (Search
  Privacy). The index folders are from this Mac; no Apple page names them.
- System Settings panes. The four panes oort clean opens are the extensions `com.apple.settings.Storage`,
  `com.apple.Software-Update-Settings.extension`, `com.apple.Time-Machine-Settings.extension` and
  `com.apple.Spotlight-Settings.extension` in `/System/Library/ExtensionKit/Extensions` on macOS 27.2, opened as
  `x-apple.systempreferences:<identifier>`. Apple does not document this form.

## Checked in a test guest, 2026-12-05

A throwaway macOS 27.2 guest (Tart, headless, 84.11 GB container), deleted afterwards. The command-line tool ran over
ssh, whose sessions had Full Disk Access in that guest, and as a launch agent in the person's session, which had none.
The app ran from its Release build with "folder by folder" answered "refused" for all three folders.

| Run | Used (volume) | Parts minus used | System Data here | Unexplained | Your files |
|---|---|---|---|---|---|
| Tool, full access | 15,899,082,752 B | 0 B | 10.22 GB | 1.86 GB | 5.62 GB |
| Tool, no access | 15,906,918,400 B | 0 B | 13.53 GB | 6.83 GB | 2.32 GB |
| Tool, full access, after a 3 GB file was snapshotted and deleted | 19,154,477,056 B | 0 B | 17.54 GB | 9.38 GB | 1.55 GB |
| App, no access, same snapshot | not read | not read | 19.07 GB | 11.98 GB | not read |

- The guest's Storage settings, read after the snapshot: 40.4 GB of 84.11 GB used; Applications 471.5 MB, Documents
  5.61 GB, macOS 26.23 GB, System Data 8.09 GB, 43.71 GB available.
- Before the snapshot, oort clean's System Data (10.22 GB) was 2.13 GB more than Storage settings' (8.09 GB). The
  unexplained part then was 1.86 GB: 183 places only an administrator reads, and what no app can see.
- `tmutil localsnapshot` ran without an administrator in the guest. Deleting the 3 GB file after the snapshot left
  the volume's used space where it was (19.2 GB before and after): the snapshot's space is in the volume's used
  figure, so it is in the unexplained part. Storage settings counts it as available, as Apple says. The purgeable
  figure did not change (3.59 GB before and after).
- After the snapshot, large files older than it shared their blocks with it. The guest's Movies folder took
  2,099,212 KB by `du` and 398.5 MB by the scan, which counts the shared part of large files once for the whole
  volume (SPEC section 4). Your files fell from 5.62 to 1.55 GB, and the report gave "up to 4.29 GB of it is large
  files that share blocks with a copy or a local snapshot". Storage settings still showed Documents at 5.61 GB. The
  rule is parked for the owner (SPEC section 2, known limits).
- Without access, the person's three folders are in the unexplained part and the app says so when the hatched block
  is pressed: "Without Full Disk Access, oort clean could not look inside Desktop, Documents, Downloads and more."
- Not checked: the app with Full Disk Access. Turning it on in the guest needs the administrator's password in macOS's
  own secure sheet, which the guest's accessibility driver cannot type into.

## Not measured, and why

- **The size of a local snapshot.** macOS gives no app this figure, with or without an administrator, through any
  public command. Snapshots are counted; their space is inside the unexplained part. oort clean never deletes or
  thins one: macOS does that itself when space is needed.
- **Anything only an administrator can read**: most of `/private/var/db` (the Spotlight index among it), parts of
  `/private/var/folders` and of the caches and logs. oort clean never runs as root (rule 9).
- **Places that need Full Disk Access**, without it: Mail, Messages, app containers, Docker, UTM, OrbStack. The
  report names each place and the access; with Full Disk Access they are measured.
- **The person's skip list**: named as kept out by the list.
- **Photos' derivatives** (thumbnails and previews inside a Photos library): Storage settings counts the library under
  Photos, not System Data, and the scan enters the library only with Full Disk Access. Not a cause.
- **Apple Intelligence models** (`/System/Library/AssetsV2/com_apple_MobileAsset_UAF_FM_*`): on macOS 27.2 Storage
  settings shows them under macOS. Not a cause; when readable they are in "other", otherwise in the unexplained part.
- **Large files that share blocks with a local snapshot** count by their private part (SPEC section 4); the rest is in
  the unexplained part, and the report says how much at most (`largeFilesSharedNotCounted`). While a snapshot is
  listed, the "Local snapshots" cause names it: "Up to X of it is blocks of your files that a snapshot also holds"
  (the owner chose this, 2026-12-05). An upper bound, not the snapshots' size: two large files that share blocks
  with each other look the same to the scan.
- **The person's folders not looked at** (Desktop, Documents and Downloads without access) are in the unexplained part,
  and so in the figure; the report names them (`yourFilesNotLookedAt`).
- **Simulator runtimes under `/System/Library/AssetsV2`** and **UTM's folder**: the places are from names seen on
  macOS 27.2 and user reports, not from Apple or UTM documentation.
