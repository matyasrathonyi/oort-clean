// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation
import Observation
import OortCleanCore

/// A folder the person chose for Files, as it is remembered between launches.
public struct ChosenFolder: Codable, Equatable, Sendable {
    public var path: String
    /// A bookmark, so a renamed or moved folder is found again.
    public var bookmark: Data?
    /// True when `bookmark` is security scoped and was made from the system's open panel. The panel is the person's
    /// own act of choosing, and the bookmark carries it to the next launch: opening it there asks nothing. Only such
    /// a bookmark re-opens a folder macOS guards (Desktop, Documents, Downloads) at launch; any other guarded folder
    /// waits for a press (`FolderStatus.askAgain`).
    public var scoped: Bool?
    public init(path: String, bookmark: Data? = nil, scoped: Bool? = nil) { self.path = path; self.bookmark = bookmark; self.scoped = scoped }
}

/// Where the chosen folders are kept.
public struct ChosenFolderStore: Sendable {
    public var load: @Sendable () -> [ChosenFolder]
    public var save: @Sendable ([ChosenFolder]) -> Void
    public init(load: @escaping @Sendable () -> [ChosenFolder], save: @escaping @Sendable ([ChosenFolder]) -> Void) {
        self.load = load; self.save = save
    }

    public static let defaultsKey = "OortCleanFilesFolders"

    /// The app's preferences.
    public static let preferences = ChosenFolderStore(
        load: {
            guard let d = UserDefaults.standard.data(forKey: defaultsKey),
                  let v = try? JSONDecoder().decode([ChosenFolder].self, from: d) else { return [] }
            return v
        },
        save: { v in
            guard RealHomeGuard.allowsPreferences(defaultsKey) else { return }
            UserDefaults.standard.set(try? JSONEncoder().encode(v), forKey: defaultsKey)
        })

    /// In memory only, for tests and the renders.
    public static func memory(_ initial: [ChosenFolder] = []) -> ChosenFolderStore {
        final class Box: @unchecked Sendable { var v: [ChosenFolder] = [] }
        let b = Box(); b.v = initial
        return ChosenFolderStore(load: { b.v }, save: { b.v = $0 })
    }
}

/// Small yes-or-no choices remembered between launches.
public struct FlagStore: Sendable {
    public var load: @Sendable (String) -> Bool
    public var save: @Sendable (String, Bool) -> Void
    public static let preferences = FlagStore(load: { UserDefaults.standard.bool(forKey: $0) }, save: {
        guard RealHomeGuard.allowsPreferences($0) else { return }
        UserDefaults.standard.set($1, forKey: $0)
    })
    public static func memory() -> FlagStore {
        final class Box: @unchecked Sendable { var v: [String: Bool] = [:]; let lock = NSLock() }
        let b = Box()
        return FlagStore(load: { k in b.lock.lock(); defer { b.lock.unlock() }; return b.v[k] ?? false },
                         save: { k, v in b.lock.lock(); b.v[k] = v; b.lock.unlock() })
    }
}

/// An offer counter in memory, for tests and the renders.
public final class MemoryOfferCounter: OfferCounting, @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [OfferEvent: Int] = [:]
    public init() {}
    public func record(_ e: OfferEvent) { lock.lock(); counts[e, default: 0] += 1; lock.unlock() }
    public func count(_ e: OfferEvent) -> Int { lock.lock(); defer { lock.unlock() }; return counts[e] ?? 0 }
    public func payload(_ e: OfferEvent) -> String { #"{"event":"\#(e.rawValue)"}"# }
    public func reset() { lock.lock(); counts = [:]; lock.unlock() }
}

@MainActor @Observable
public final class FilesModel: CleanFlow {
    /// The folders offered as buttons: where a person's own files usually are.
    public static let usual = ["Desktop", "Documents", "Downloads", "Movies", "Pictures", "Music"]

    public enum FolderStatus: Equatable, Sendable {
        /// Not chosen: shown as not looked at, never guessed.
        case notLooked
        /// Being read. For Desktop, Documents and Downloads, macOS may be asking the person now.
        case reading
        case read(Int64)
        /// macOS did not allow it, or it could not be read.
        case notAllowed
        /// iCloud keeps it: not touched here.
        case cloud
        /// Not a folder oort clean looks in, with the reason.
        case refused(String)
        /// Chosen before, in a place macOS guards, and not opened at launch because opening it might make macOS ask.
        /// Read again only when the person presses it.
        case askAgain
    }

    public struct Folder: Identifiable, Equatable, Sendable {
        public var path: String
        public var status: FolderStatus
        public var id: String { path }
        public var name: String { (path as NSString).lastPathComponent }
    }

    public enum Show: String, CaseIterable, Sendable { case largest, old }

    /// When a file counts as old: not changed, and not opened in an app as far as Spotlight knows, for this long.
    public enum OldAfter: Int, CaseIterable, Sendable {
        case halfYear = 182, year = 365, twoYears = 730
        public var title: String {
            switch self {
            case .halfYear: "6 months"
            case .year: "a year"
            case .twoYears: "2 years"
            }
        }
    }

    public enum SortKey: String, Sendable { case size, lastUsed, name }

    public private(set) var folders: [Folder] = []
    public private(set) var index: FilesIndex?
    /// When the read shown was saved, while a fresh read runs. Nil once it is fresh.
    public private(set) var savedAt: Date?
    public private(set) var scanning = false
    /// The largest files of a first read that is still running.
    public private(set) var streamed: [(path: String, record: FileRecord)]?
    public var show: Show = .largest { didSet { rebuildRows() } }
    /// The detail level the person chose: the list, the folders and Full Disk Access. Remembered between launches.
    /// The legend's filter: only files of this kind stand out on the Map; the rest of each folder is set aside in
    /// one block. Nil shows every kind.
    public var kindFilter: Category.FileTint? { didSet { if kindFilter != oldValue { rebuildMap(arrival: .reflow) } } }

    /// What each kind of file takes in the chosen folders, for the legend: kinds present, in the legend's order.
    public var kindTotals: [(Category.FileTint, Int64)] {
        guard let idx = index else { return [] }
        var t: [Category.FileTint: Int64] = [:]
        for f in idx.files { t[FilesMap.tint(f.kind), default: 0] += f.allocated }
        return Category.FileTint.allCases.compactMap { k in t[k].flatMap { $0 > 0 ? (k, $0) : nil } }
    }

    public var detail: Bool = false { didSet { if detail != oldValue { services.flags.save(Self.detailKey, detail) } } }
    static let detailKey = "OortCleanFilesDetail"
    /// What the files not used for `oldAfter` take: the page's headline figure.
    public private(set) var oldBytes: Int64 = 0
    /// The files the list may show (none kept, hidden ones only when listed), and those of them not opened for
    /// `oldAfter`: what the offer is made of.
    private(set) var offerPool: [Int32] = []
    private(set) var oldFiles: [Int32] = []
    /// Kept as Settings' "Old means" (`Prefs.oldAfterDays`); the segments in Details change the same preference.
    public var oldAfter: OldAfter = .year {
        didSet { if oldAfter != oldValue { services.prefs.set(Prefs.oldAfterDays, oldAfter.rawValue) }; rebuildRows() }
    }
    /// Settings' "Large files from" (`Prefs.largeMinMB`), in bytes: the largest list shows files of this size and more.
    public var largeMin: Int64 = 1 << 20 { didSet { if largeMin != oldValue { rebuildRows() } } }
    /// Settings' "List hidden files" (`Prefs.listHidden`).
    public var listsHidden = true { didSet { if listsHidden != oldValue { rebuildRows() } } }
    public var sortKey: SortKey = .size { didSet { rebuildRows() } }
    public var ascending = false { didSet { rebuildRows() } }
    /// The files listed now, as indexes into `index.files`, in the order shown.
    public private(set) var rows: [Int32] = []
    /// What the listed files take together. With "Old" it equals `oldBytes`, the headline.
    public private(set) var rowsBytes: Int64 = 0
    /// Bumped whenever `rows` or what a row shows changes, so the table reloads only then.
    public private(set) var rowsVersion = 0
    /// The selected files, as indexes into `index.files`. What "Remove" and "Keep in oort" act on.
    public var selection: Set<Int32> = [] {
        didSet {
            // Never a kept file (SPEC section 3, rule 11), whatever selected it.
            if selection.contains(where: { isKept(path(row: $0)) }) { selection = selection.filter { !isKept(path(row: $0)) } }
            if selection != oldValue { selectionChanged() }
        }
    }
    /// What removing each selected file gives back, by path: its APFS private size.
    public private(set) var privateBytes: [String: Int64] = [:]
    /// What removing each selected file gives back once macOS removes the local snapshots that hold it, beyond its
    /// private size, by path.
    public private(set) var heldBySnapshots: [String: Int64] = [:]
    /// What a snapshot another app made holds of each selected file, by path (`PrivateSize.Reading.heldByOtherSnapshots`).
    public private(set) var heldByOtherSnapshots: [String: Int64] = [:]
    /// The volume's snapshots as each file's reading saw them, by path, checked again at clean time.
    public private(set) var snapshotsSeen: [String: SnapshotState] = [:]
    /// When Spotlight last saw a file opened, for the files that look old by their last change.
    public private(set) var lastOpened: [String: Date] = [:]
    public var step: JunkModel.Step = .none {
        didSet { if step == .none, oldValue != .none { reviewEnded() } }
    }
    /// True while and after a clean that frees its space at once (the Settings switch, read when the clean starts).
    public private(set) var freesAtOnce = true
    /// The person's keep and skip entries as last read, each also resolved. Nil when the lists could not be read:
    /// then no file can be selected.
    @ObservationIgnored var keptRoots: [String]? = []
    /// The offer of oort as the pane's state: the true size it was pressed for, the figure of its pane. Nil when not
    /// shown.
    public internal(set) var offer: Int64? { didSet { if offer == nil && oldValue != nil { offerEnded() } } }
    /// The words beside the offer's figure ("not opened in a year").
    public private(set) var offerQualifier = ""
    /// The files the offer is about, as indexes into `index.files`, lit on the Map while the pane is open; the rest
    /// of each folder is set aside. Nil: the Files Map is drawn whole.
    var offerLit: Set<Int32>?
    /// The disk's Map with the person's own files lit, when the offer came from the Overview's line: its amount is the
    /// own files on the whole disk, which the Files Map cannot draw.
    public private(set) var offerMap: MapModel?
    /// Set by the app: the Overview's Map, for the offer that came from the Overview's line.
    @ObservationIgnored public var diskTree: (@MainActor () -> MapNode?)?
    public private(set) var held: [HeldClean] = []
    public private(set) var message: String?
    /// Duplicates in the chosen folders, as a state of the pane. Nil when not shown (FilesModel+Duplicates.swift).
    public internal(set) var dupes: DupesState? {
        didSet { if dupes?.report != oldValue?.report || dupes?.ticked != oldValue?.ticked || dupes?.keeper != oldValue?.keeper { dupesChanged() } }
    }
    /// The copies Duplicates shows, as indexes into `index.files`, lit on the Map while the state is open. Nil when
    /// Duplicates is closed or still comparing.
    var dupesLit: Set<Int32>?
    /// The ticked copies, as indexes, drawn in the colour of what goes.
    var dupesTicked: Set<Int32> = []
    @ObservationIgnored var dupesCancel: ScanCancellation?
    public let map: MapModel
    public let services: Services
    public var home: String { services.home }
    /// Set by the app: the system's open panel, opened at a folder or where it last was. Returns the chosen folder
    /// with a security-scoped bookmark made from the panel's own URL.
    public var openPanel: (@MainActor (_ at: String?) async -> ChosenFolder?)?
    /// Set by the app: "Never Touch This" from the list's menu adds the path to Settings' keep list.
    @ObservationIgnored public var neverTouch: (@MainActor (String) -> Void)?
    public var offerEnabled: Bool
    /// Set by the app for a session that began with no saved Map: the offer of oort waits for a later launch
    /// (SPEC section 7).
    public var firstLaunch = false
    /// Whether a "Keep in oort" control may show now: the Settings switch is on and this is not the first launch.
    public var offerShows: Bool { offerEnabled && !firstLaunch }
    public private(set) var oortInstalled = false
    var mapFiles: [MapID: Int32] = [:]
    /// The folder behind each folder block of the Map (`FilesMap.Result.folders`).
    var mapFolders: [MapID: Int32] = [:]
    /// A folder in the exact list, drawn as one block in the colour of what goes (FilesModel+MapMenu.swift).
    var goingFolder: Int32?
    /// A folder chosen only so a block of the Overview's Map could be removed. Dropped again when the removal ends,
    /// unless what it removed is held and needs it to be put back (FilesModel+MapMenu.swift).
    var temporaryRoot: String?
    var temporaryHeld = false
    /// The last thing a block's menu started that runs on (reading a file's size, dropping a temporary choice), so a
    /// test can wait for it.
    @ObservationIgnored var menuTask: Task<Void, Never>?
    private var started = false
    private var generation = 0

    public init(services: Services) {
        self.services = services
        map = MapModel(services: services)
        folders = Self.usual.map { Folder(path: services.home + "/" + $0, status: .notLooked) }
        detail = services.flags.load(Self.detailKey)
        offerEnabled = services.prefs.get(Prefs.showOortOffer)
        oldAfter = OldAfter(rawValue: services.prefs.get(Prefs.oldAfterDays)) ?? .year
        largeMin = Int64(services.prefs.get(Prefs.largeMinMB)) << 20
        listsHidden = services.prefs.get(Prefs.listHidden)
        map.onPick = { [weak self] id in
            guard let self, self.mapFiles[id] != nil else { return false }
            self.pick(id)
            return true
        }
        map.menu = { [weak self] id in self?.blockMenu(id) ?? .none }
    }

    // MARK: start

    /// The first visit to Files: the remembered folders and the saved read, at once. Nothing is read before the
    /// person opens the tab, and nothing outside the folders they chose.
    public func appear() async { _ = await appearReading() }

    /// `appear`, and true when this call was the first visit, which reads the chosen folders afresh.
    func appearReading() async -> Bool {
        guard !started else { return false }
        started = true
        oortInstalled = services.oortInstalled()
        // Saved once more, so the copy `oortclean mcp` reads matches the choice (Services.live).
        services.chosenFolders.save(services.chosenFolders.load())
        let chosen = reopenChosen()
        guard !chosen.isEmpty else { return true }
        if let path = services.filesStorePath {
            let saved = await Task.detached(priority: .userInitiated) { FilesIndex.load(from: path) }.value
            if let saved, Set(saved.roots) == Set(chosen) {
                install(saved, arrival: .instant)
                savedAt = Date(timeIntervalSince1970: saved.scannedAt)
            }
        }
        await loadHeld()
        await scan()
        return true
    }

    /// Every folder the person chose. The removal engine's allowed roots are exactly these.
    var chosenPaths: [String] { services.chosenFolders.load().map(\.path) }
    /// The chosen folders that are read now: all of them except those waiting for a press.
    var readPaths: [String] { chosenPaths.filter { !waiting.contains($0) } }
    /// Chosen folders in a guarded place that were not opened at launch (`FolderStatus.askAgain`).
    private var waiting: Set<String> = []
    /// Folders macOS guards with a prompt, as this person's paths. Desktop, Documents and Downloads, and every
    /// other protected place (`ProtectedPlaces.underHome`).
    func isGuarded(_ path: String) -> Bool { ProtectedPlaces.isProtected(path, home: home) }
    /// True when this app may open a guarded folder without macOS asking: Full Disk Access, or macOS allowed that
    /// folder when it was asked folder by folder (SPEC section 8).
    func mayOpenGuarded(_ path: String) -> Bool {
        services.fullDiskAccess() || services.access.load().allowed.contains { home + "/" + $0 == path }
    }

    /// The remembered folders at launch. Nothing is opened here that could make macOS ask: a folder in a guarded
    /// place is re-opened only through the open panel's security-scoped bookmark, or with Full Disk Access, and
    /// otherwise waits for the person's press. Returns the folders to read.
    func reopenChosen() -> [String] {
        var chosen = services.chosenFolders.load()
        var changed = false
        for (i, c) in chosen.enumerated() {
            guard isGuarded(c.path), !mayOpenGuarded(c.path) else { setStatus(c.path, .reading); continue }
            if c.scoped == true, let b = c.bookmark, let p = services.openScopedBookmark(b) {
                if p != c.path, !chosen.contains(where: { $0.path == p }) { chosen[i].path = p; changed = true }
                setStatus(chosen[i].path, .reading)
            } else {
                waiting.insert(c.path)
                setStatus(c.path, .askAgain)
            }
        }
        if changed { services.chosenFolders.save(chosen) }
        return readPaths
    }

    private func setStatus(_ path: String, _ s: FolderStatus) {
        if let i = folders.firstIndex(where: { $0.path == path }) { folders[i].status = s } else { folders.append(Folder(path: path, status: s)) }
    }

    // MARK: choosing

    /// A press on one of the usual folders, or on a folder that waits for a press. A folder macOS guards (Desktop,
    /// Documents, Downloads) opens the system's open panel at that folder when the app has one: choosing it there
    /// is the person's consent, macOS asks nothing more, and the panel's bookmark re-opens it at the next launch.
    public func press(_ path: String) async {
        if isGuarded(path), !mayOpenGuarded(path), let panel = openPanel {
            guard let c = await panel(path) else { return }
            await choose(c.path, chosen: c)
        } else {
            await choose(path)
        }
    }

    /// Chooses a folder. `chosen` carries the open panel's bookmark when it came from there.
    public func choose(_ path: String, chosen: ChosenFolder? = nil) async {
        if let why = refusal(path) {
            setStatus(path, why == Self.cloudText ? .cloud : .refused(why))
            return
        }
        let known = services.chosenFolders.load().contains(where: { $0.path == path })
        guard !known || waiting.contains(path) else { return }
        // A guarded folder is opened once on its own first, on this press, so if macOS asks, it asks now, and the
        // read of the other folders never waits for the answer. A refusal is shown, not saved.
        setStatus(path, .reading)
        let probe = services.canOpenFolder
        guard await Task.detached(priority: .userInitiated, operation: { probe(path) }).value else {
            setStatus(path, known ? .askAgain : .notAllowed)
            return
        }
        waiting.remove(path)
        var c = services.chosenFolders.load()
        let entry = chosen ?? ChosenFolder(path: path, bookmark: try? URL(fileURLWithPath: path).bookmarkData(options: []))
        if let i = c.firstIndex(where: { $0.path == path }) {
            if chosen != nil { c[i] = entry }
        } else {
            c.append(entry)
        }
        services.chosenFolders.save(c)
        setStatus(path, .reading)
        await scan()
    }

    /// "Choose a folder": the system's own open panel.
    public func chooseOther() async {
        guard let c = await openPanel?(nil) else { return }
        await choose(c.path, chosen: c)
    }

    /// Stops looking at a folder. Nothing on disk changes.
    public func forget(_ path: String) async {
        waiting.remove(path)
        services.chosenFolders.save(services.chosenFolders.load().filter { $0.path != path })
        if Self.usual.contains((path as NSString).lastPathComponent) && (path as NSString).deletingLastPathComponent == home {
            setStatus(path, .notLooked)
        } else {
            folders.removeAll { $0.path == path }
        }
        selection = selection.filter { !isSameOrUnderPath(self.path(row: $0), path) }
        await scan()
    }

    static let cloudText = "Kept by iCloud, not touched here."

    /// Why a folder is not one Files looks in, or nil.
    public func refusal(_ path: String) -> String? {
        let home = self.home
        if CloudPlaces.containsCloudComponent(path) || services.isCloudFolder(path) { return Self.cloudText }
        if path == "/" || isSameOrUnderPath(home, path) { return "That folder holds your whole home folder. Choose a folder inside it." }
        var st = stat(), hs = stat()
        if lstat(path, &st) == 0, lstat(home, &hs) == 0, st.st_dev != hs.st_dev {
            return "oort clean looks only at folders on this Mac's startup disk for now."
        }
        if path.split(separator: "/").contains(where: { ProtectedPlaces.isLibrary(name: $0) }) {
            return "Photos, Music and TV keep their own libraries. Manage them in those apps."
        }
        if let d = services.denyList?.denial(for: path, home: home, allowingOwnFiles: true),
           d.ownFiles != true || !isSameOrUnderPath(path, home + "/" + d.pattern) {
            return "oort clean does not look here: \(d.reason)"
        }
        return nil
    }

    // MARK: reading

    public func scan() async {
        let roots = readPaths
        generation += 1
        // Nothing chosen any more: a read still running for the folders chosen before is dropped when it ends.
        guard !roots.isEmpty else { index = nil; scanning = false; streamed = nil; rows = []; rowsVersion += 1; return }
        let g = generation
        scanning = true
        let first = index == nil
        if first { streamed = [] }
        var opts = FilesScanOptions.forChosen(roots, home: home, fullDiskAccess: services.fullDiskAccess())
        opts.onProgress = { [weak self] p in
            guard first, !p.finished else { return }
            Task { @MainActor in self?.stream(p, roots: roots, generation: g) }
        }
        let o = opts, read = services.filesRead
        let idx = await Task.detached(priority: .userInitiated) { read(roots, o) }.value
        guard g == generation else { return }
        scanning = false
        streamed = nil
        savedAt = nil
        for (i, r) in roots.enumerated() {
            switch idx.folders[i].notEntered {
            case .entered: setStatus(r, .read(idx.folderTotals()[i]))
            case .cloud: setStatus(r, .cloud)
            case .refused, .protected: setStatus(r, .notAllowed)
            case .otherVolume: setStatus(r, .refused("Not on this Mac's startup disk."))
            }
        }
        install(idx, arrival: first ? .biggestFirst : .reflow)
        if let path = services.filesStorePath {
            Task.detached(priority: .utility) { try? idx.save(to: path) }
        }
        await readLastOpened()
    }

    private func stream(_ p: FilesProgress, roots: [String], generation g: Int) {
        guard g == generation, scanning, streamed != nil else { return }
        streamed = p.largest
        let r = FilesMap.tree(streamed: p.largest, roots: roots)
        mapFiles = [:]
        mapFolders = [:]
        map.set(r.tree, arrival: map.tree == nil ? .biggestFirst : .reflow)
    }

    /// Shows a read directly. Used by the benchmark.
    public func show(_ idx: FilesIndex) { install(idx, arrival: .instant) }

    /// Shows a first read as it streams in. Used by the renders; the app reaches it through `scan`.
    public func previewStreaming(_ largest: [(path: String, record: FileRecord)], roots: [String]) {
        generation += 1
        scanning = true
        streamed = []
        for r in roots { setStatus(r, .reading) }
        stream(FilesProgress(seconds: 0.2, filesSeen: largest.count, bytesSoFar: 0, largest: largest, finished: false),
               roots: roots, generation: generation)
    }

    func install(_ idx: FilesIndex, arrival: MapArrival) {
        // The selection follows its files into the new read, by path.
        let wanted = Set(selectedPaths)
        index = idx
        var sel = Set<Int32>()
        if !wanted.isEmpty {
            for i in idx.files.indices where wanted.contains(idx.path(file: i)) { sel.insert(Int32(i)) }
        }
        selection = sel
        rebuildRows()
        rebuildMap(arrival: arrival)
    }

    /// Files that look old by their last change: ask Spotlight when they were last opened, off the main thread.
    private func readLastOpened() async {
        guard let idx = index else { return }
        let cutoff = services.now().addingTimeInterval(-Double(OldAfter.halfYear.rawValue) * 86_400)
        let candidates = idx.files.indices.filter { idx.files[$0].modifiedDate < cutoff }
            .sorted { idx.files[$0].allocated > idx.files[$1].allocated }.prefix(20_000).map { idx.path(file: $0) }
        guard !candidates.isEmpty else { return }
        let read = services.lastOpened
        let found = await Task.detached(priority: .utility) { () -> [String: Date] in
            var out: [String: Date] = [:]
            for p in candidates { if let d = read(p) { out[p] = d } }
            return out
        }.value
        guard !found.isEmpty, found != lastOpened else { return }
        lastOpened = found
        rebuildRows()
    }

    /// When a file was last used, as far as this Mac records it: the later of its last change and the last time
    /// Spotlight saw it opened in an app. Reading a file does not change its access time on APFS (measured), so the
    /// access time is not used.
    public func lastUsed(_ i: Int) -> Date {
        guard let idx = index else { return .distantPast }
        let m = idx.files[i].modifiedDate
        if let o = lastOpened[idx.path(file: i)], o > m { return o }
        return m
    }

    public func isOld(_ i: Int) -> Bool {
        lastUsed(i) < services.now().addingTimeInterval(-Double(oldAfter.rawValue) * 86_400)
    }

    /// True when a part of `path` below the chosen folder that holds it starts with a dot.
    static func isHidden(_ path: String, roots: [String]) -> Bool {
        let root = roots.filter { path.hasPrefix($0 + "/") }.max { $0.count < $1.count } ?? ""
        return path.dropFirst(root.count).split(separator: "/").contains { $0.hasPrefix(".") }
    }

    private func rebuildRows() {
        guard let idx = index else { rows = []; rowsBytes = 0; oldBytes = 0; offerPool = []; oldFiles = []; rowsVersion += 1; return }
        var r = Array(idx.files.indices.map(Int32.init))
        // A file under a keep entry is never offered (SPEC section 3, rule 11): not listed, not selectable.
        readKeptRoots()
        if let k = keptRoots, !k.isEmpty { r.removeAll { isKept(idx.path(file: Int($0))) } }
        // Hidden files: a name with a leading dot, or inside such a folder, under the chosen folder.
        if !listsHidden { r.removeAll { Self.isHidden(idx.path(file: Int($0)), roots: idx.roots) } }
        let old = r.filter { isOld(Int($0)) }
        oldBytes = old.reduce(0) { $0 + idx.files[Int($1)].allocated }
        offerPool = r; oldFiles = old
        if show == .old { r = old } else if largeMin > idx.minListed { r.removeAll { idx.files[Int($0)].allocated < largeMin } }
        switch sortKey {
        case .size: r.sort { idx.files[Int($0)].allocated > idx.files[Int($1)].allocated }
        case .lastUsed:
            let used = r.map { lastUsed(Int($0)) }
            let order = r.indices.sorted { used[$0] < used[$1] }
            r = order.map { r[$0] }
        case .name: r.sort { idx.files[Int($0)].name.localizedStandardCompare(idx.files[Int($1)].name) == .orderedAscending }
        }
        if ascending { r.reverse() }
        rows = r
        rowsBytes = r.reduce(0) { $0 + idx.files[Int($1)].allocated }
        rowsVersion += 1
    }

    func rebuildMap(arrival: MapArrival) {
        guard let idx = index else { return }
        // Duplicates open: its copies are lit and the ticked ones go; the selection is not drawn behind them. The
        // offer open: the files it is about are lit in one tint (`FilesMap.offerTint`).
        let offering = offer != nil && offerLit != nil
        let sel = offering ? [] : dupesLit != nil ? dupesTicked : selection
        let opened = lastOpened
        let r = FilesMap.tree(idx, selected: sel, only: kindFilter, going: goingFolder, lit: offering ? offerLit : dupesLit,
                              aside: offering ? FilesMap.offerAside : FilesMap.copiesAside,
                              litTint: offering ? FilesMap.offerTint : nil) { i in
            let m = idx.files[i].modifiedDate
            if let o = opened[idx.path(file: i)], o > m { return o }
            return m
        }
        mapFiles = r.files
        mapFolders = r.folders
        map.set(r.tree, arrival: arrival)
    }

    // MARK: selection

    public func path(row i: Int32) -> String { index?.path(file: Int(i)) ?? "" }

    /// True for a file the person keeps, or for every file while the keep list cannot be read.
    public func isKept(_ path: String) -> Bool {
        guard let k = keptRoots else { return true }
        return k.contains { isSameOrUnderPath(path, $0) }
    }

    func readKeptRoots() {
        guard let l = try? services.personalLists.load() else { keptRoots = nil; return }
        keptRoots = (l.keep + l.skip).flatMap { e in [e] + (resolvedPathUI(e).map { $0 == e ? [] : [$0] } ?? []) }
    }

    /// The keep or skip list changed in Settings: what is listed and selectable follows at once, and a skip folder is
    /// not read again.
    public func listsChanged() async {
        rebuildRows()
        selection = selection.filter { !isKept(path(row: $0)) }
        if let d = dupes, d.report != nil { dupes = keptAware(d) }
        if !readPaths.isEmpty, started { await scan() }
    }

    private func pick(_ id: MapID) {
        // Duplicates open: a lit copy's block ticks it, as its row does; the copy that stays does nothing.
        if step == .none, dupesLit != nil {
            if let i = mapFiles[id], dupesLit?.contains(i) == true { toggleDuplicate(path(row: i)) }
            return
        }
        guard step == .none, offer == nil, let i = mapFiles[id], !isKept(path(row: i)) else { return }
        if selection.contains(i) { selection.remove(i) } else { selection.insert(i) }
    }

    public var selectedPaths: [String] {
        guard let idx = index else { return [] }
        return selection.filter { Int($0) < idx.files.count }.map { idx.path(file: Int($0)) }
    }

    private func selectionChanged() {
        rebuildMap(arrival: .reflow)
        let missing = selectedPaths.filter { privateBytes[$0] == nil }
        guard !missing.isEmpty else { return }
        let read = services.freesReadings
        Task {
            let got = await Task.detached(priority: .userInitiated) { read(missing) }.value
            for (p, v) in got {
                guard let v else { continue }
                privateBytes[p] = v.frees
                if v.heldBySnapshots > 0 { heldBySnapshots[p] = v.heldBySnapshots }
                if v.heldByOtherSnapshots > 0 { heldByOtherSnapshots[p] = v.heldByOtherSnapshots }
                snapshotsSeen[p] = v.snapshots
            }
        }
    }

    /// Allocated bytes of the selection.
    public var selectedBytes: Int64 {
        guard let idx = index else { return 0 }
        return selection.reduce(0) { $0 + (Int($1) < idx.files.count ? idx.files[Int($1)].allocated : 0) }
    }

    /// What removing the selection would give back: each file's private size where read, else its allocated size,
    /// plus what local snapshots hold of it, which comes back once macOS removes them (`selectedLater`).
    public var selectedFrees: Int64 { selectedNow + selectedLater }

    /// What removing the selection gives back at once.
    public var selectedNow: Int64 {
        guard let idx = index else { return 0 }
        return selection.reduce(0) { t, i in
            guard Int(i) < idx.files.count else { return t }
            return t + (privateBytes[idx.path(file: Int(i))] ?? idx.files[Int(i)].allocated)
        }
    }

    /// What removing the selection gives back only once macOS removes the local snapshots that hold it.
    public var selectedLater: Int64 {
        guard let idx = index else { return 0 }
        return selection.reduce(0) { t, i in Int(i) < idx.files.count ? t + (heldBySnapshots[idx.path(file: Int(i))] ?? 0) : t }
    }

    // MARK: removing (the same engine, plan, checks, holding folder and question as Junk)

    var cleanVerb: String { "Remove" }

    func reviewSentence(_ plan: CleanPlan) -> String {
        // "One copy of each file stays" only when every item names the copy that stays: the engine refuses to move a
        // copy whose kept copy is gone, changed or in the same plan, so then it is true.
        if !plan.items.isEmpty && plan.items.allSatisfy({ $0.keeps != nil }) { return duplicatesReviewSentence(plan) }
        // What goes, as the subject of the sentence: files, or a whole folder from a block of the Map (itemCount set).
        let n = plan.items.count, folders = plan.items.filter { $0.itemCount != nil }
        let subject: String, many: Bool
        if folders.isEmpty {
            subject = Format.count(n, "file", "files"); many = n != 1
        } else if n == 1, let c = folders[0].itemCount {
            subject = c == 0 ? "This empty folder" : "This folder and the \(Format.count(c, "item", "items")) in it"; many = c > 0
        } else {
            subject = folders.count == n ? Format.count(n, "folder", "folders") : Format.count(n, "item", "items"); many = n != 1
        }
        if !services.keepsRemoved {
            return "These are your own files. \(subject) \(many ? "are" : "is") deleted for good. This cannot be undone."
        }
        return "These are your own files. \(subject) \(many ? "move" : "moves") to Recently removed and \(many ? "are" : "is") kept 7 days, so you can put \(many ? "them" : "it") back, unless you free the space. Nothing else is touched."
    }

    public func bytes(of plan: CleanPlan) -> Int64 { plan.upTo }

    /// The exact list of the selection, before anything moves.
    public func askToRemove() {
        guard let idx = index, !selection.isEmpty else { return }
        review(selection.filter { Int($0) < idx.files.count }.map { fileItem($0, in: idx) })
    }

    /// The plan item of one listed file, with what its reading says it frees.
    func fileItem(_ i: Int32, in idx: FilesIndex) -> PlanItem {
        let p = idx.path(file: Int(i))
        let f = idx.files[Int(i)]
        return PlanItem(ruleId: HeldClean.ownFilesRule, path: p, identity: f.identity, allocated: f.allocated,
                        privateBytes: privateBytes[p], heldBySnapshots: heldBySnapshots[p],
                        heldByOtherSnapshots: heldByOtherSnapshots[p], snapshotsSeen: snapshotsSeen[p])
    }

    /// The exact list of these items, as a state of the pane. The one way into a removal from Files: "Remove" under
    /// the selection, and "Remove" in a block's menu on the Map.
    func review(_ list: [PlanItem]) {
        let items = list.sorted { $0.allocated > $1.allocated }
        offer = nil
        // The review's Map shows every file that goes: the whole of the chosen folders, not the block it was inside.
        map.zoom(to: FilesMap.rootID)
        step = .confirming(services.keeping(CleanPlan(rulesVersion: services.rules.rulesVersion, denyListVersion: services.denyList?.listVersion ?? "",
                                                      home: home, items: items, commands: [])))
    }

    public func cancel() { step = .none }

    public func confirmClean() async {
        guard case .confirming(let plan) = step else { return }
        let frees = !services.keepsRemoved
        freesAtOnce = frees
        step = .cleaning
        let make = services.filesEngine, roots = readPaths, snapshots = services.snapshots
        let result = await Task.detached(priority: .userInitiated) { () -> Result<(RemovalReport, [String: Int64]), Error> in
            Result {
                guard let e = try make(roots, true) else { throw CocoaError(.fileNoSuchFile) }
                let rep = frees ? e.runAndFree(plan) : e.run(plan, mode: .remove)
                // Read again after the gain was measured (`JunkModel.run`).
                return (rep, plan.laterStill(now: snapshots))
            }
        }.value
        switch result {
        case .failure(let e): step = .failed("Nothing was removed. \(e)")
        case .success(let (rep, later)):
            let shown = Dictionary(plan.items.map { ($0.path, $0.privateBytes ?? $0.allocated) }, uniquingKeysWith: { a, _ in a })
            let moved = rep.items.filter { $0.status == .moved }
            if frees {
                step = .freed(FreeOutcome(freedAtOnce: rep, shown: shown, later: later, heldByOther: plan.heldByOtherSnapshotsByPath))
            } else {
                step = .cleaned(CleanOutcome(moved: moved, notMoved: rep.items.filter { $0.status != .moved }, commands: [],
                                             movedBytes: moved.reduce(0) { $0 + (shown[$1.path] ?? $1.allocated) + (later[$1.path] ?? 0) },
                                             cleanFolder: rep.holdingFolder,
                                             gained: zip2(rep.availableBefore, rep.availableAfter).map { $1 - $0 }))
            }
            if !frees && !moved.isEmpty && temporaryRoot != nil { temporaryHeld = true }
            // The files and folders that left leave the Map: their blocks fold away and the rest close over the room.
            let gone = Set(rep.gone.map(\.path))
            dupesRemoved(gone)
            if let idx = index { install(Self.without(gone, in: idx), arrival: .reflow) }
        }
        await loadHeld()
    }

    public func loadHeld() async {
        let make = services.filesEngine, roots = chosenPaths
        guard !roots.isEmpty else { held = []; return }
        held = await Task.detached { () -> [HeldClean] in
            guard let e = try? make(roots, false) else { return [] }
            return HeldClean.read(e, ownFiles: true)
        }.value
    }

    public func putBack(_ clean: HeldClean, only entry: HeldClean.Entry? = nil) async {
        let make = services.filesEngine, roots = chosenPaths, folder = clean.folder
        let only = entry.map { Set([$0.heldName]) }
        let rep = await Task.detached { () -> RemovalReport? in
            (try? make(roots, false))?.putBack(cleanFolder: folder, only: only, mode: .remove)
        }.value
        let notBack = rep?.items.filter { $0.status != .putBack }.count ?? 1
        message = notBack == 0 ? nil : "\(Format.count(notBack, "file was", "files were")) not put back. A put-back never overwrites, and the file stays held."
        await loadHeld()
        await scan()
    }

    public func putBackFromResult(_ clean: HeldClean) async { step = .none; await putBack(clean) }

    public func freeNow(_ folder: String, onlyNotDeleted: Bool = false) async {
        step = .freeing
        let wasHeld = held.first { $0.folder == folder }
        let make = services.filesEngine, roots = chosenPaths
        let result = await Task.detached { () -> Result<RemovalReport, Error> in
            Result {
                guard let e = try make(roots, false) else { throw CocoaError(.fileNoSuchFile) }
                return onlyNotDeleted ? e.finishDeletes(cleanFolder: folder) : e.freeNow(cleanFolder: folder, mode: .remove)
            }
        }.value
        switch result {
        case .failure(let e): step = .failed("Nothing was freed. \(e)")
        case .success(let rep):
            let done = rep.items.filter { $0.status == .freed }
            let failed = rep.items.filter { $0.status != .freed }
            let removed: [RemovedItem] = failed.isEmpty && !onlyNotDeleted
                ? (wasHeld.map { $0.entries + $0.notDeleted }?.map { RemovedItem(path: $0.originalPath, bytes: $0.allocated) } ?? [])
                : done.map { RemovedItem(path: $0.path, bytes: $0.allocated) }
            step = .freed(FreeOutcome(freedItems: done.count, failed: failed, expected: done.reduce(0) { $0 + $1.allocated },
                                      gained: zip2(rep.availableBefore, rep.availableAfter).map { $1 - $0 },
                                      freeBefore: rep.availableBefore, freeAfter: rep.availableAfter, removed: removed))
        }
        await loadHeld()
    }

    public func freeNowAfterClean() async {
        guard case .cleaned(let o) = step, let f = o.cleanFolder else { step = .none; return }
        await freeNow(f)
    }

    public func done() async { step = .none; await scan() }

    // MARK: the offer of oort

    /// A "Keep in oort" control appeared. Counted once per launch.
    public func offerAppeared() { if offerEnabled { services.offerCounter.record(.shown) } }

    /// What an offer is about: its amount, the words beside it, and the files the Map lights. The amount is always
    /// the sum of those files, so the entry, the pane's figure and the Map name one number.
    public struct OfferSubject: Equatable, Sendable {
        public var bytes: Int64
        public var qualifier: String
        /// Indexes into `index.files`. Nil: the whole Files Map (a first read still running).
        public var files: Set<Int32>?
    }

    /// The offer beside "Review", with nothing selected: what the page then shows. In Details, the listed files (the
    /// headline is their total). Zoomed into a folder, its files not opened in a year, or all its files when none
    /// is old. Otherwise the files not opened in a year (the headline), or all the files when none is old. Nil while
    /// there is nothing to offer.
    public var offerSubject: OfferSubject? {
        guard let idx = index else {
            guard let t = map.tree, t.bytes > 0 else { return nil }
            return OfferSubject(bytes: t.bytes, qualifier: "found so far", files: nil)
        }
        func sum(_ s: some Sequence<Int32>) -> Int64 { s.reduce(0) { $0 + idx.files[Int($1)].allocated } }
        let oldWords = "not opened in \(oldAfter.title)"
        if detail {
            let q = show == .old ? oldWords : "in \(Format.count(rows.count, "file", "files")) of \(Self.largeTitle(largeMin)) or more"
            return subject(rows, sum(rows), q)
        }
        if let f = map.focusNode, f.id != FilesMap.rootID, !f.children.isEmpty, let folder = mapFolders[f.standsFor ?? f.id] {
            let inside = offerPool.filter { isInside(file: $0, folder: folder, idx) }
            let old = inside.filter { isOld(Int($0)) }
            return old.isEmpty ? subject(inside, sum(inside), "in \(f.name)") : subject(old, sum(old), oldWords)
        }
        return oldFiles.isEmpty ? subject(offerPool, sum(offerPool), "in the folders you chose") : subject(oldFiles, oldBytes, oldWords)
    }

    /// The offer for the selected files.
    public var selectionOffer: OfferSubject? {
        selection.isEmpty ? nil : subject(Array(selection), selectedBytes, "in \(Format.count(selection.count, "file", "files")) you chose")
    }

    private func subject(_ files: [Int32], _ bytes: Int64, _ q: String) -> OfferSubject? {
        bytes > 0 ? OfferSubject(bytes: bytes, qualifier: q, files: Set(files)) : nil
    }

    /// Settings' "Large means" as the page names it.
    static func largeTitle(_ bytes: Int64) -> String {
        let mb = Int(bytes >> 20)
        return mb >= 1000 ? "\(mb / 1000) GB" : "\(mb) MB"
    }

    private func isInside(file: Int32, folder: Int32, _ idx: FilesIndex) -> Bool {
        var f = idx.files[Int(file)].folder
        while f >= 0 {
            if f == folder { return true }
            f = idx.folders[Int(f)].parent
        }
        return false
    }

    /// "Keep in oort" was pressed in Files: the pane shows the amount and the Map lights those files.
    public func showOffer(_ s: OfferSubject) {
        guard offerEnabled, s.bytes > 0 else { return }
        services.offerCounter.record(.pressed)
        step = .none
        offerMap = nil
        offerLit = s.files
        offerQualifier = s.qualifier
        offer = s.bytes
        if s.files != nil { rebuildMap(arrival: .reflow) }
    }

    /// The Overview's line was pressed, for the person's own files on the whole disk: the pane shows the disk's Map
    /// with those files lit (`OortOffer.ownFilesLit`).
    public func showOffer(_ bytes: Int64) {
        guard offerEnabled else { return }
        services.offerCounter.record(.pressed)
        step = .none
        if offerLit != nil { offerLit = nil; rebuildMap(arrival: .reflow) }
        offerQualifier = "of your own files"
        offerMap = diskTree?().map { t in
            let m = MapModel(services: services)
            m.set(OortOffer.ownFilesLit(t), arrival: .instant)
            return m
        }
        offer = bytes
    }

    public func closeOffer() { offer = nil }

    private func offerEnded() {
        offerMap = nil
        if offerLit != nil { offerLit = nil; rebuildMap(arrival: .reflow) }
    }

    /// Opens oort when it is on this Mac, otherwise oort's website. Nothing else is sent anywhere.
    public func openOort() {
        services.openURL(services.oortAppURL() ?? OortOffer.website)
    }
}

func resolvedPathUI(_ p: String) -> String? {
    guard let r = realpath(p, nil) else { return nil }
    defer { free(r) }
    return String(cString: r)
}

func isSameOrUnderPath(_ p: String, _ root: String) -> Bool { p == root || p.hasPrefix(root == "/" ? "/" : root + "/") }
