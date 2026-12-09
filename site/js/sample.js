// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The sample Mac of this website: one made-up Mac, the same on every section. It is a sample, not a promise; the
// page says so once. Sizes are in GB. Every sum below is true and is checked when the module loads (a wrong sum
// is an error in the console, never a silently different figure).
//
// The Mac: an ordinary person's Mac with a 500 GB disk, nearly full. The capacity is the one the app's own 500 GB
// samples use (Sources/OortCleanDev/Dummy/DummyScenarios.swift). App names are made up.

export const DISK = 494.4;
export const FREE = 6.3;
export const USED = 488.1;

// What oort clean found that can go. `ticked` is what the app ticks by itself: only what rebuilds by itself
// (docs/SPEC.md, section 2, "Junk"). The rest is listed and goes only when the person ticks it.
export const PILE = [
  { id: 'caches', name: 'App caches', gb: 21.4, ticked: true, icon: 'caches', what: 'Files apps keep so they start or load faster. Apps make them again.' },
  { id: 'browsers', name: 'Browser caches', gb: 9.3, ticked: true, icon: 'globe', what: 'Copies of pages your browsers keep. Cookies, passwords and sign-ins are never touched.' },
  { id: 'trash', name: 'Trash', gb: 13.6, ticked: false, icon: 'trash', what: 'What is in the Trash now. It does not come back, so you tick it yourself.' },
  { id: 'installers', name: 'Old installers', gb: 9.2, ticked: false, icon: 'download', what: 'Disk images and installer packages in Downloads older than 14 days.' },
  { id: 'leftovers', name: 'Leftovers of removed apps', gb: 7.9, ticked: false, icon: 'app-missing', what: 'What 3 apps you already removed left behind.' },
];
// The same pile, piece by piece, for the hero's heap: each cache named for its app, each installer and each removed
// app on its own. `kind` is the id of its line in PILE; the pieces of a kind add up to it. `short` is the name on a
// small piece. The caches agree with APPS below, the leftovers with REMOVED.
export const HEAP = [
  { id: 'music', kind: 'caches', name: 'Music Player cache', short: 'Music Player', gb: 5.8, icon: 'music' },
  { id: 'game', kind: 'caches', name: 'Game Launcher cache', short: 'Game Launcher', gb: 4.3, icon: 'cube' },
  { id: 'video', kind: 'caches', name: 'Video Editor cache', short: 'Video Editor', gb: 3.7, icon: 'film' },
  { id: 'player', kind: 'caches', name: 'Video Player cache', short: 'Video Player', gb: 2.9, icon: 'film' },
  { id: 'more', kind: 'caches', name: '3 more app caches', short: '3 more', gb: 1.8, icon: 'caches' },
  { id: 'photo', kind: 'caches', name: 'Photo Studio cache', short: 'Photo Studio', gb: 1.7, icon: 'image' },
  { id: 'chat', kind: 'caches', name: 'Chat cache', short: 'Chat', gb: 1.2, icon: 'cloud' },
  { id: 'safari', kind: 'browsers', name: 'Safari cache', short: 'Safari', gb: 4.7, icon: 'globe' },
  { id: 'browser', kind: 'browsers', name: 'Browser cache', short: 'Browser', gb: 4.6, icon: 'globe' },
  { id: 'trash', kind: 'trash', name: 'Trash', short: 'Trash', gb: 13.6, icon: 'trash' },
  { id: 'dmg1', kind: 'installers', name: 'Video Editor 3.dmg', short: 'Video Editor 3.dmg', gb: 4.4, icon: 'download' },
  { id: 'dmg2', kind: 'installers', name: 'Game installer.pkg', short: 'Game installer.pkg', gb: 2.9, icon: 'download' },
  { id: 'dmg3', kind: 'installers', name: 'Printer setup.dmg', short: 'Printer setup', gb: 1.9, icon: 'download' },
  { id: 'left1', kind: 'leftovers', name: 'Old Game, removed', short: 'Old Game', gb: 4.2, icon: 'app-missing' },
  { id: 'left2', kind: 'leftovers', name: 'Scanner Tool, removed', short: 'Scanner Tool', gb: 2.3, icon: 'app-missing' },
  { id: 'left3', kind: 'leftovers', name: 'Trial Editor, removed', short: 'Trial Editor', gb: 1.4, icon: 'app-missing' },
];
export const GO = 30.7;            // one press: the ticked part of the pile
export const FREE_AFTER = 37;      // FREE + GO
export const GO_ALL = 61.4;        // the whole pile, when the person ticks the rest
export const FREE_ALL = 67.7;      // FREE + GO_ALL

// Where the disk went: the Map's blocks. A block's children add up to it; the three top blocks add up to USED.
// `go` marks what one press removes (inside "Caches and logs").
export const MAP = [
  { id: 'files', name: 'Your files', gb: 262.4, kids: [
    { name: 'Pictures', gb: 121.8, kids: [{ name: 'Photos Library', gb: 114.6 }, { name: 'Screenshots', gb: 7.2 }] },
    { name: 'Movies', gb: 44.7, kids: [{ name: 'Lecture recording.mov', gb: 18.4 }, { name: 'Holiday 2021.mov', gb: 9.6 }, { name: 'Holiday 2021 copy.mov', gb: 9.6 }, { name: 'Screen recording.mov', gb: 6.2 }, { gb: 0.9 }] },
    { name: 'Documents', gb: 34.9, kids: [{ name: 'Old phone backup.zip', gb: 14.1 }, { name: 'Work', gb: 9.8 }, { name: 'Scans', gb: 6.4 }, { name: 'Taxes', gb: 4.6 }] },
    { name: 'Downloads', gb: 27.6, kids: [{ name: 'Old installers', gb: 9.2 }, { name: 'Family photos export.zip', gb: 5.5 }, { name: 'Family photos export 2.zip', gb: 5.5 }, { gb: 7.4 }] },
    { name: 'Trash', gb: 13.6 },
    { name: 'Music', gb: 13.4 },
    { name: 'Desktop', gb: 6.4 },
  ] },
  { id: 'system', name: 'macOS and system', gb: 133.1, kids: [
    { name: 'Caches and logs', gb: 36.2, kids: [{ name: 'App caches', gb: 21.4, go: true }, { name: 'Browser caches', gb: 9.3, go: true }, { name: 'Logs', gb: 5.5 }] },
    { name: 'iPhone and iPad backups', gb: 27.2 },
    { name: 'macOS itself', gb: 18.4 },
    { name: 'Mail', gb: 11.6 },
    { name: 'macOS updates', gb: 10.8 },
    { name: 'Messages', gb: 8.9 },
    { name: 'Only macOS can read', gb: 6.4 },
    { name: 'Sleep image', gb: 5.6 },
    { name: 'Other system files', gb: 4.6 },
    { name: 'Spotlight index', gb: 3.4 },
  ] },
  { id: 'apps', name: 'Apps', gb: 92.6, kids: [
    { name: 'Applications', gb: 54.2, kids: [{ name: 'Video Editor', gb: 7.4 }, { name: 'Office', gb: 4.6 }, { name: 'Photo Studio', gb: 4.1 }, { name: 'Music Maker', gb: 3.2 }, { name: 'Game Launcher', gb: 11.6 }, { name: 'Design Suite', gb: 9.2 }, { name: 'Music Player', gb: 7.7 }, { name: '41 more apps', gb: 6.4 }] },
    { name: 'App data', gb: 38.4, kids: [{ name: 'Music Maker sounds', gb: 10.6 }, { name: 'Video Editor', gb: 6.1 }, { name: 'Photo Studio', gb: 3.9 }, { name: 'Chat', gb: 3.6 }, { name: 'Game Launcher', gb: 7.9 }, { name: 'Other apps', gb: 6.3 }] },
  ] },
];

// What is in System Data: the causes, with the app's own names and its own sentences
// (Sources/OortCleanCore/SystemData/SystemDataCatalog.swift). On the Map they are the "macOS and system" block
// without macOS itself, and they add up to that. Local snapshots are counted and never sized: their space is inside
// what only macOS can read.
export const SYSTEM = 114.7;
export const CAUSES = [
  { id: 'caches', name: 'Caches and logs', gb: 36.2, what: 'Files apps and macOS keep to work faster, and records of what they did.', todo: 'oort clean frees 30.7 GB of it in one press.', act: 'clean' },
  { id: 'backups', name: 'iPhone and iPad backups', gb: 27.2, what: 'Backups of devices made with this Mac, and their software updates.', todo: 'Open Finder, then the device, then Manage Backups.', act: 'you' },
  { id: 'mail', name: 'Mail', gb: 11.6, what: "Mail's messages and attachments stored on this Mac.", todo: 'It stays until the messages are deleted.', act: 'you' },
  { id: 'updates', name: 'macOS updates and installers', gb: 10.8, what: 'A macOS update downloaded and waiting, or a macOS installer app.', todo: 'macOS clears a waiting update when it needs the space.', act: 'macos' },
  { id: 'messages', name: 'Messages', gb: 8.9, what: 'Messages and their attachments stored on this Mac.', todo: 'It goes only when Messages is set to keep messages for 30 days or a year.', act: 'you' },
  { id: 'unread', name: 'Only macOS can read', gb: 6.4, what: 'Folders only an administrator can read, the file system\'s own bookkeeping, and 4 local snapshots.', todo: 'oort clean never asks for an administrator password to read them.', act: 'none' },
  { id: 'sleep', name: 'Sleep image', gb: 5.6, what: 'Where macOS keeps a copy of memory so the Mac can sleep safely.', todo: 'Nothing to do. This is normal.', act: 'none' },
  { id: 'other', name: 'Other app and system files', gb: 4.6, what: 'Named files of apps and macOS that belong to no cause above.', todo: 'Nothing to do.', act: 'none' },
  { id: 'spotlight', name: 'Spotlight index', gb: 3.4, what: 'The index that makes Spotlight search fast.', todo: 'Nothing to do. This is normal.', act: 'none' },
];

// Apps at their true size: the app itself, and what belongs to it elsewhere (the app's parts, docs/SPEC.md,
// "Apps"). Six of the sample Mac's apps, and three apps that were removed and left something.
export const APPS = [
  { id: 've', name: 'Video Editor', icon: 'film', app: 7.4, support: 6.1, caches: 3.7 },
  { id: 'mm', name: 'Music Maker', icon: 'music', app: 3.2, support: 10.6, caches: 0.8 },
  { id: 'ps', name: 'Photo Studio', icon: 'image', app: 4.1, support: 3.9, caches: 1.7 },
  { id: 'br', name: 'Browser', icon: 'globe', app: 0.8, support: 2.3, caches: 4.6 },
  { id: 'of', name: 'Office', icon: 'folder', app: 4.6, support: 1.5, caches: 0.4 },
  { id: 'ch', name: 'Chat', icon: 'cloud', app: 0.5, support: 3.6, caches: 1.2 },
];
export const REMOVED = [
  { id: 'r1', name: 'Old Game', left: 4.2 },
  { id: 'r2', name: 'Scanner Tool', left: 2.3 },
  { id: 'r3', name: 'Trial Editor', left: 1.4 },
];

// Your own files, as Largest, Old and Duplicates see them (docs/SPEC.md, "Your own files"). `months` is how long
// ago the file was last opened; `twin` names a group of copies of the same file.
export const FILES = [
  { id: 'f1', name: 'Lecture recording.mov', kind: 'film', gb: 18.4, months: 26 },
  { id: 'f2', name: 'Old phone backup.zip', kind: 'box', gb: 14.1, months: 31 },
  { id: 'f3', name: 'Holiday 2021.mov', kind: 'film', gb: 9.6, months: 40, twin: 'a' },
  { id: 'f4', name: 'Holiday 2021 copy.mov', kind: 'film', gb: 9.6, months: 40, twin: 'a' },
  { id: 'f5', name: 'Screen recording.mov', kind: 'film', gb: 6.2, months: 1 },
  { id: 'f6', name: 'Family photos export.zip', kind: 'box', gb: 5.5, months: 19, twin: 'c' },
  { id: 'f7', name: 'Family photos export 2.zip', kind: 'box', gb: 5.5, months: 19, twin: 'c' },
  { id: 'f8', name: 'Podcast raw.wav', kind: 'music', gb: 4.8, months: 14 },
  { id: 'f9', name: 'Thesis scans.pdf', kind: 'image', gb: 3.9, months: 52 },
  { id: 'f10', name: 'Presentation final.key', kind: 'folder', gb: 2.7, months: 3, twin: 'b' },
  { id: 'f11', name: 'Presentation final 2.key', kind: 'folder', gb: 2.7, months: 3, twin: 'b' },
  { id: 'f12', name: 'Game capture.mov', kind: 'film', gb: 2.1, months: 8 },
];

// A size as the page writes it: "21.4 GB", "37 GB", "900 MB".
export const gb = (v) => (v >= 1 ? `${+v.toFixed(2)} GB` : `${Math.round(v * 1000)} MB`);

// ---- the sums, checked
const near = (a, b) => Math.abs(a - b) < 0.005;
const sum = (list, f = (x) => x.gb) => list.reduce((s, x) => s + f(x), 0);
const check = (ok, what) => { if (!ok) console.error(`sample.js: ${what} does not add up`); };
check(near(FREE + USED, DISK), 'free and used');
check(near(sum(PILE.filter((p) => p.ticked)), GO), 'the ticked pile');
check(near(sum(PILE), GO_ALL), 'the whole pile');
for (const p of PILE) check(near(sum(HEAP.filter((h) => h.kind === p.id)), p.gb), `the heap's ${p.name}`);
check(near(FREE + GO, FREE_AFTER) && near(FREE + GO_ALL, FREE_ALL), 'free after a clean');
check(near(sum(MAP), USED), 'the Map');
(function walk(list) { for (const b of list) if (b.kids) { check(near(sum(b.kids), b.gb), `the Map's ${b.name}`); walk(b.kids); } })(MAP);
const sys = MAP.find((b) => b.id === 'system');
check(near(sum(CAUSES), SYSTEM) && near(sys.gb - sys.kids.find((k) => k.name === 'macOS itself').gb, SYSTEM), 'System Data');
