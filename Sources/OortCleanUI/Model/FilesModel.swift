// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation
import Observation
import OortCleanCore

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

/// The person's own files as lists on the Overview (SPEC section 2): Largest, Old and Duplicates are views of the
/// Overview's Details that light their files on the one Map. Nothing is read at file level until the person opens
/// one of them. The folders read are the folders of the home folder that the Map counts as the person's own files
/// and that macOS lets oort clean open without asking (`readPaths`); nobody chooses them one by one.
@MainActor @Observable
public final class FilesModel: CleanFlow {
    /// What a folder of the person's own files is now, for the line that names what was not looked at.
    public enum FolderStatus: Equatable, Sendable {
        /// Being read.
        case reading
        case read(Int64)
        /// macOS did not allow it, or it could not be read. It is never asked for here.
        case notAllowed
        /// iCloud keeps it: not touched here.
        case cloud
        /// Not a folder oort clean looks in, with the reason.
        case refused(String)
    }

    public struct Folder: Identifiable, Equatable, Sendable {
        public var path: String
        public var status: FolderStatus
        public var id: String { path }
        public var name: String { (path as NSString).lastPathComponent }
    }

    /// The views of the Overview's Details that list the person's own files. Nil: "Everything", the disk as it is.
    public enum Lens: String, CaseIterable, Sendable { case largest, old, duplicates }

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

    /// The folders of the person's own files and what is known of each, in the home folder's order.
    public private(set) var folders: [Folder] = []
    public private(set) var index: FilesIndex?
    /// When the read shown was saved, while a fresh read runs. Nil once it is fresh.
    public private(set) var savedAt: Date?
    public private(set) var scanning = false
    /// The view of Details shown now. Nil: Everything.
    public internal(set) var lens: Lens?
    public var show: Show = .largest { didSet { if show != oldValue { rebuildRows() } } }
    /// What the files not used for `oldAfter` take.
    public private(set) var oldBytes: Int64 = 0
    /// Kept as Settings' "Old means" (`Prefs.oldAfterDays`); the Old view's segments change the same preference.
    public var oldAfter: OldAfter = .year {
        didSet { if oldAfter != oldValue { services.prefs.set(Prefs.oldAfterDays, oldAfter.rawValue) }; rebuildRows() }
    }
    /// Settings' "Large files from" (`Prefs.largeMinMB`), in bytes: the largest list shows files of this size and more.
    public var largeMin: Int64 = 1 << 20 { didSet { if largeMin != oldValue { rebuildRows() } } }
    /// Settings' "List hidden files" (`Prefs.listHidden`).
    public var listsHidden = true { didSet { if listsHidden != oldValue { rebuildRows() } } }
    /// The files listed now, as indexes into `index.files`, largest first.
    public private(set) var rows: [Int32] = []
    /// What the listed files take together: the view's headline.
    public private(set) var rowsBytes: Int64 = 0
    /// Bumped whenever `rows` or what a row shows changes.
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
    /// The files the offer is about, as indexes into `index.files`, lit on the Map while the pane is open.
    var offerLit: Set<Int32>?
    /// The disk's Map with the person's own files lit, when the offer came from the Overview's line: its amount is the
    /// own files on the whole disk.
    public private(set) var offerMap: MapModel?
    /// Set by the app: the Overview's Map, which the views light their files on.
    @ObservationIgnored public var diskTree: (@MainActor () -> MapNode?)?
    /// Set by the app: the folder a block of the Overview's Map stands for.
    @ObservationIgnored public var diskPath: (@MainActor (MapNode) -> String?)?
    public private(set) var held: [HeldClean] = []
    public private(set) var message: String?
    /// Duplicates, as the Duplicates view. Nil when not shown; a nil report while reading or comparing
    /// (FilesModel+Duplicates.swift).
    public internal(set) var dupes: DupesState? {
        didSet { if dupes?.report != oldValue?.report || dupes?.ticked != oldValue?.ticked || dupes?.keeper != oldValue?.keeper { dupesChanged() } }
    }
    /// The copies Duplicates shows, as indexes into `index.files`, lit on the Map. Nil while comparing.
    var dupesLit: Set<Int32>?
    /// The ticked copies, as indexes, drawn in the colour of what goes.
    var dupesTicked: Set<Int32> = []
    @ObservationIgnored var dupesCancel: ScanCancellation?
    /// The Map the views draw: the Overview's disk with the files of the view lit and the rest quiet.
    public let map: MapModel
    public let services: Services
    public var home: String { services.home }
    /// Set by the app: "Never Touch This" from a row's menu adds the path to Settings' keep list.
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
    /// A block of the Overview's Map in the exact list, from its context menu: the Map shows the disk with that block
    /// in the colour of what goes while the list is open (FilesModel+MapMenu.swift).
    public internal(set) var diskGoing: MapID?
    /// The last thing a block's menu started that runs on, so a test can wait for it.
    @ObservationIgnored var menuTask: Task<Void, Never>?
    private var started = false
    private var generation = 0

    public init(services: Services) {
        self.services = services
        map = MapModel(services: services)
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

    // MARK: the views

    /// Opens a view of Details, or goes back to Everything with nil. The first view opened reads the folders of the
    /// person's own files: nothing file-level is read before. Duplicates compares contents only while it is open.
    public func open(_ l: Lens?) async {
        select(l)
        guard lens != nil else { return }
        if await appearReading() { return }
        await compareIfWanted()
    }

    /// `open`'s part that changes what is shown, at once. Reads nothing.
    public func select(_ l: Lens?) {
        guard l != lens else { return }
        if l != .duplicates, dupes != nil { closeDuplicates() }
        if offer != nil { offer = nil }
        if !selection.isEmpty, l == nil || l == .duplicates { selection = [] }
        lens = l
        switch l {
        case nil: return
        case .largest: show = .largest
        case .old: show = .old
        case .duplicates: if dupes == nil { dupes = DupesState() }
        }
        rebuildMap(arrival: .reflow)
    }

    /// True when the Map of the view shown can be drawn: its read is in and, for Duplicates, its copies compared.
    /// Until then the Overview's own Map stays, so it never blanks.
    public var lensMapReady: Bool {
        guard let l = lens, index != nil, map.tree != nil else { return false }
        return l != .duplicates || dupesLit != nil || dupes?.report?.groups.isEmpty == true
    }

    /// True when the Overview shows this model's Map in place of its own: a view whose Map is ready, or a block of
    /// the disk in the exact list.
    public var showsMap: Bool {
        if diskGoing != nil, case .confirming = step { return map.tree != nil }
        if offer != nil { return offerMap == nil && offerLit != nil && map.tree != nil }
        return lensMapReady
    }

    /// `open`'s first read, and true when this call was it.
    func appearReading() async -> Bool {
        guard !started else { return false }
        started = true
        oortInstalled = services.oortInstalled()
        refreshFolders()
        let roots = readPaths
        guard !roots.isEmpty else { return true }
        if let path = services.filesStorePath {
            let saved = await Task.detached(priority: .userInitiated) { FilesIndex.load(from: path) }.value
            if let saved, Set(saved.roots) == Set(roots) {
                install(saved, arrival: .instant)
                savedAt = Date(timeIntervalSince1970: saved.scannedAt)
            }
        }
        await loadHeld()
        await scan()
        return true
    }

    /// The folders directly in the home folder that the engine of the person's own files may remove inside: every
    /// folder except Library and Applications (Junk and Apps remove there, by their rules) and except what `refusal`
    /// turns down (a cloud folder, another volume, a library, the deny list). Its allowed roots are these. A dot
    /// folder is one of them, as it was when a block's menu chose the folder that holds it: a block inside it can be
    /// removed from its menu; the lists never read it.
    public var engineRoots: [String] {
        services.homeFolders().filter { p in
            let n = (p as NSString).lastPathComponent
            return n != "Library" && n != "Applications" && refusal(p) == nil
        }
    }

    /// The folders of the person's own files: the visible engine roots the Map counts as "Your files" (Developer is
    /// drawn as developer and tools, `MapAdapter`).
    public var ownRoots: [String] {
        engineRoots.filter { let n = ($0 as NSString).lastPathComponent; return !n.hasPrefix(".") && n != "Developer" }
    }

    /// The folders of the person's own files that are read: all of them except a folder macOS guards and has not
    /// allowed (SPEC section 8). Such a folder is never opened or asked for here; it is named as not looked at.
    var readPaths: [String] { ownRoots.filter { !isGuarded($0) || mayOpenGuarded($0) } }
    /// Folders macOS guards with a prompt, as this person's paths. Desktop, Documents and Downloads, and every
    /// other protected place (`ProtectedPlaces.underHome`).
    func isGuarded(_ path: String) -> Bool { ProtectedPlaces.isProtected(path, home: home) }
    /// True when this app may open a guarded folder without macOS asking: Full Disk Access, or macOS allowed that
    /// folder when it was asked folder by folder (SPEC section 8).
    func mayOpenGuarded(_ path: String) -> Bool {
        services.fullDiskAccess() || services.access.load().allowed.contains { home + "/" + $0 == path }
    }

    /// What is known of each folder of the person's own files before a read: being read, kept by iCloud, or not
    /// allowed by macOS. Opens nothing.
    func refreshFolders() {
        var out: [Folder] = []
        for p in services.homeFolders() {
            let n = (p as NSString).lastPathComponent
            guard !n.hasPrefix("."), n != "Library", n != "Applications", n != "Developer" else { continue }
            if let why = refusal(p) {
                if why == Self.cloudText { out.append(Folder(path: p, status: .cloud)) }
                continue
            }
            let old = folders.first { $0.path == p }?.status
            out.append(Folder(path: p, status: isGuarded(p) && !mayOpenGuarded(p) ? .notAllowed : old ?? .reading))
        }
        folders = out
    }

    /// The folders of the person's own files that were not looked at: macOS did not allow them, iCloud keeps them,
    /// or they could not be read. Named on the view, never guessed.
    public var notLooked: [Folder] {
        folders.filter { f in
            switch f.status {
            case .notAllowed, .cloud, .refused: true
            case .reading, .read: false
            }
        }
    }

    private func setStatus(_ path: String, _ s: FolderStatus) {
        if let i = folders.firstIndex(where: { $0.path == path }) { folders[i].status = s } else { folders.append(Folder(path: path, status: s)) }
    }

    static let cloudText = "Kept by iCloud, not touched here."

    /// Why a folder is not one oort clean looks in or removes from, or nil.
    public func refusal(_ path: String) -> String? {
        let home = self.home
        if CloudPlaces.containsCloudComponent(path) || services.isCloudFolder(path) { return Self.cloudText }
        if path == "/" || isSameOrUnderPath(home, path) { return "That folder holds your whole home folder." }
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
        refreshFolders()
        let roots = readPaths
        generation += 1
        // Nothing to read: a read still running for other folders is dropped when it ends.
        guard !roots.isEmpty else { index = nil; scanning = false; rebuildRows(); return }
        let g = generation
        scanning = true
        services.shareReadFolders(roots)
        let opts = FilesScanOptions.forChosen(roots, home: home, fullDiskAccess: services.fullDiskAccess())
        let first = index == nil
        let read = services.filesRead
        let idx = await Task.detached(priority: .userInitiated) { read(roots, opts) }.value
        guard g == generation else { return }
        scanning = false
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
        await compareIfWanted()
        await readLastOpened()
    }

    /// Shows a read directly. Used by the benchmark and the renders.
    public func show(_ idx: FilesIndex) { install(idx, arrival: .instant) }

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

    /// True when a part of `path` below the folder read that holds it starts with a dot.
    static func isHidden(_ path: String, roots: [String]) -> Bool {
        let root = roots.filter { path.hasPrefix($0 + "/") }.max { $0.count < $1.count } ?? ""
        return path.dropFirst(root.count).split(separator: "/").contains { $0.hasPrefix(".") }
    }

    private func rebuildRows() {
        guard let idx = index else { rows = []; rowsBytes = 0; oldBytes = 0; rowsVersion += 1; return }
        var r = Array(idx.files.indices.map(Int32.init))
        // A file under a keep entry is never offered (SPEC section 3, rule 11): not listed, not selectable.
        readKeptRoots()
        if let k = keptRoots, !k.isEmpty { r.removeAll { isKept(idx.path(file: Int($0))) } }
        // Hidden files: a name with a leading dot, or inside such a folder, under the folder read.
        if !listsHidden { r.removeAll { Self.isHidden(idx.path(file: Int($0)), roots: idx.roots) } }
        let old = r.filter { isOld(Int($0)) }
        oldBytes = old.reduce(0) { $0 + idx.files[Int($1)].allocated }
        if show == .old { r = old } else if largeMin > idx.minListed { r.removeAll { idx.files[Int($0)].allocated < largeMin } }
        r.sort { idx.files[Int($0)].allocated > idx.files[Int($1)].allocated }
        rows = r
        rowsBytes = r.reduce(0) { $0 + idx.files[Int($1)].allocated }
        rowsVersion += 1
        if lens == .largest || lens == .old { rebuildMap(arrival: .reflow) }
    }

    /// What the list's headline says beside its total.
    public var listQualifier: String {
        show == .old ? "not opened in \(oldAfter.title)" : "in \(Format.count(rows.count, "file", "files")) of \(Self.largeTitle(largeMin)) or more"
    }

    /// The view's Map: the Overview's disk with the files of the view lit in the files colour (orange when selected
    /// or ticked) and everything else as quiet "Other files" blocks; the offer's pane lights the files of its amount.
    func rebuildMap(arrival: MapArrival) {
        guard let idx = index else { return }
        let offering = offer != nil && offerLit != nil
        let lit: Set<Int32>
        let sel: Set<Int32>
        let aside: FilesMap.Aside
        if offering {
            lit = offerLit ?? []; sel = []; aside = FilesMap.offerAside
        } else {
            switch lens {
            case nil: return
            case .duplicates:
                guard let d = dupesLit else { return }
                lit = d; sel = dupesTicked; aside = FilesMap.copiesAside
            case .largest, .old:
                lit = Set(rows); sel = selection; aside = FilesMap.listAside
            }
        }
        let opened = lastOpened
        let r = FilesMap.tree(idx, selected: sel, going: goingFolder, lit: lit, aside: aside, litTint: FilesMap.offerTint) { i in
            let m = idx.files[i].modifiedDate
            if let o = opened[idx.path(file: i)], o > m { return o }
            return m
        }
        mapFiles = r.files
        mapFolders = r.folders
        let tree = diskTree?().map { disk in FilesMap.onDisk(disk, files: r, roots: idx.roots, path: { [diskPath] n in diskPath?(n) }, aside: aside) } ?? r.tree
        map.set(tree, arrival: map.tree == nil ? .instant : arrival)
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
        if started { await scan() }
    }

    private func pick(_ id: MapID) {
        // Duplicates open: a lit copy's block ticks it, as its row does; the copy that stays does nothing.
        if step == .none, lens == .duplicates, dupesLit != nil {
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

    /// The exact list of these items, as a state of the Overview's stage. The one way into a removal of the person's
    /// own files: "Remove" under a list, and "Remove" in a block's menu on the Map.
    func review(_ list: [PlanItem]) {
        let items = list.sorted { $0.allocated > $1.allocated }
        offer = nil
        // The review's Map shows every file that goes: the whole disk, not the block it was inside.
        map.zoomHome()
        step = .confirming(services.keeping(CleanPlan(rulesVersion: services.rules.rulesVersion, denyListVersion: services.denyList?.listVersion ?? "",
                                                      home: home, items: items, commands: [])))
    }

    public func cancel() { step = .none }

    public func confirmClean() async {
        guard case .confirming(let plan) = step else { return }
        let frees = !services.keepsRemoved
        freesAtOnce = frees
        step = .cleaning
        let make = services.filesEngine, roots = engineRoots, snapshots = services.snapshots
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
            // The files and folders that left leave the Map: their blocks fold away and the rest close over the room.
            let gone = Set(rep.gone.map(\.path))
            dupesRemoved(gone)
            if let idx = index, diskGoing == nil { install(Self.without(gone, in: idx), arrival: .reflow) }
        }
        await loadHeld()
    }

    public func loadHeld() async {
        let make = services.filesEngine, roots = engineRoots, store = services.personalLists
        guard !roots.isEmpty else { held = []; return }
        held = await Task.detached { () -> [HeldClean] in
            guard let e = try? make(roots, false) else { return [] }
            return HeldClean.read(e, ownFiles: true, lists: try? store.load())
        }.value
    }

    public func putBack(_ clean: HeldClean, only entry: HeldClean.Entry? = nil) async {
        let make = services.filesEngine, roots = engineRoots, folder = clean.folder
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
        let make = services.filesEngine, roots = engineRoots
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

    public func done() async {
        let fromDisk = diskGoing != nil
        step = .none
        if !fromDisk, started { await scan() }
    }

    // MARK: the offer of oort

    /// A "Keep in oort" control appeared. Counted once per launch.
    public func offerAppeared() { if offerEnabled { services.offerCounter.record(.shown) } }

    /// What an offer is about: its amount, the words beside it, and the files the Map lights. The amount is always
    /// the sum of those files, so the entry, the pane's figure and the Map name one number.
    public struct OfferSubject: Equatable, Sendable {
        public var bytes: Int64
        public var qualifier: String
        /// Indexes into `index.files`. Nil: no file is lit.
        public var files: Set<Int32>?
    }

    /// The offer beside Largest's or Old's list, with nothing selected: the files the list shows, whose total is
    /// the view's headline. Nil in any other view, or while there is nothing to offer.
    public var offerSubject: OfferSubject? {
        guard index != nil, lens == .largest || lens == .old else { return nil }
        return subject(rows, rowsBytes, listQualifier)
    }

    /// The offer for the selected files.
    public var selectionOffer: OfferSubject? {
        selection.isEmpty ? nil : subject(Array(selection), selectedBytes, "in \(Format.count(selection.count, "file", "files")) you chose")
    }

    private func subject(_ files: [Int32], _ bytes: Int64, _ q: String) -> OfferSubject? {
        bytes > 0 ? OfferSubject(bytes: bytes, qualifier: q, files: Set(files)) : nil
    }

    /// Settings' "Large files from" as the view names it.
    static func largeTitle(_ bytes: Int64) -> String {
        let mb = Int(bytes >> 20)
        return mb >= 1000 ? "\(mb / 1000) GB" : "\(mb) MB"
    }

    /// "Keep in oort" was pressed beside a list: the pane shows the amount and the Map lights those files.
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
        oortInstalled = services.oortInstalled()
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
