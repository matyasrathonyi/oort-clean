// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import AppKit
import Darwin
import Foundation
import OortCleanCore
import OortCleanMenu
import os

let log = Logger(subsystem: "com.oortdrive.clean", category: "scan")

/// What the screens read and do, as functions, so tests and the offscreen renderer can give their own.
public struct Services: Sendable {
    public var home: String
    public var rules: RuleSet
    /// Reads the Overview. Read-only.
    public var overview: @Sendable () throws -> Overview
    /// Reads the Overview and, while the scan index is in memory, the folders the Map shows. Read-only. When nil,
    /// the Map is drawn from the Overview alone, one level deep.
    public var overviewWithFolders: (@Sendable () throws -> (Overview, MapFolders?))?
    /// The volume's free space now. Read-only: a fact of the file system, not a scan, so it is read at any time.
    public var freeSpace: @Sendable () -> Int64?
    /// The volume's size, a fact of the file system like the free space. Nil: not known.
    public var capacity: @Sendable () -> Int64? = { nil }
    /// A session that shows the saved Overview and Map at once, then a fresh one, then changes while the app runs.
    /// Read-only on the disk; it writes only its own cache. Nil: the Overview is read with `overviewWithFolders`.
    /// `savedOnly`: the session shows what was saved and reads nothing of the disk (a launch with Settings' "Scan when
    /// oort clean opens" off, the default; the owner, 2026-12-07).
    public var session: (@Sendable (_ savedOnly: Bool) -> any OverviewSource)?
    /// Junk's last read as the app saved it, shown with its age at launch, never cleaned from (`SavedJunkRead`). Nil:
    /// none saved, or Settings' "Keep the Map for an instant launch" is off.
    public var savedJunk: @Sendable () -> SavedJunkRead? = { nil }
    /// Saves Junk's read for the next launch, unless Settings' "Keep the Map for an instant launch" is off.
    public var saveJunk: @Sendable (SavedJunkRead) -> Void = { _ in }
    /// When each tool's own cleanup last ran from this app (`ToolRuns`), kept across launches in the app's own folder.
    public var toolRuns: @Sendable () -> ToolRuns = { ToolRuns() }
    /// Writes that record. Off the main thread.
    public var saveToolRuns: @Sendable (ToolRuns) -> Void = { _ in }
    /// Matches the rules against the disk. Read-only.
    public var junkReport: @Sendable () throws -> JunkReport
    /// `junkReport` that also tells, as it reads, which rule it starts and each rule's group once matched
    /// (`Matcher.report(onEvent:)`), so Junk's pile builds itself while the rules run (docs/DESIGN.md section 4, "A
    /// scan"). Nil: Junk shows its read only when it is whole.
    public var junkReading: (@Sendable (@escaping @Sendable (JunkScanEvent) -> Void) throws -> JunkReport)? = nil
    /// The private size of each path: what removing it gives back. Read-only.
    public var privateSizes: @Sendable ([String]) -> [String: Int64?]
    /// `privateSizes` with the bytes that another name of a hard-linked file keeps (`PrivateSize.Reading`). By
    /// default made from `privateSizes`, with none kept.
    public var freesReadings: @Sendable ([String]) -> [String: PrivateSize.Reading?]
    /// The snapshots of the volume that holds a path, read again (not from a list older than a second). A clean
    /// checks with it that what a reading counted as later still is (`CleanPlan.laterStill`).
    public var snapshots: @Sendable (String) -> SnapshotState = { _ in .unknown }
    /// The removal engine. With `create` false it returns nil when nothing was ever held, and makes no folder.
    public var engine: @Sendable (_ create: Bool) throws -> (any CleanEngine)?
    public var now: @Sendable () -> Date
    /// Opens a System Settings pane. The app never presses this itself.
    public var openSettings: @Sendable (URL) -> Void

    // Files. Each has a harmless default, so tests and the renders name only what they use.
    /// True when the app has Full Disk Access. Asks for nothing.
    public var fullDiskAccess: @Sendable () -> Bool = { false }
    /// Where the Files read is saved. Nil: not saved.
    public var filesStorePath: String?
    /// Reads the folders of the person's own files, for the Overview's Largest, Old and Duplicates. Read-only.
    public var filesRead: @Sendable (_ roots: [String], _ options: FilesScanOptions) -> FilesIndex = { roots, o in
        FilesScanner(options: o).scan(roots)
    }
    /// The removal engine of the person's own files, with these folders as its allowed roots. With `create` false it
    /// returns nil when nothing was ever held.
    public var filesEngine: @Sendable (_ roots: [String], _ create: Bool) throws -> (any CleanEngine)? = { _, _ in nil }
    /// The folders directly in the home folder, as paths. Listing the home folder reads names only and raises no
    /// prompt. Nothing inside them is opened here.
    public var homeFolders: @Sendable () -> [String] = { [] }
    /// The folders the Overview's lists read, written for `oortclean mcp` so an agent reads no other folder.
    public var shareReadFolders: @Sendable ([String]) -> Void = { _ in }
    /// Finds duplicate files in a Files read. Read-only: it reads the contents of files in the folders read only.
    public var findDuplicates: @Sendable (FilesIndex, ScanCancellation) -> DuplicateReport = { idx, _ in
        DuplicateReport(roots: idx.roots, minSize: DuplicateFinder.defaultMinSize, groups: [], compared: 0, bytesRead: 0,
                        skipped: .init(), cancelled: false, seconds: 0)
    }
    /// Opens a folder and closes it again: true when this app may read it. For a folder macOS guards this is the
    /// moment macOS asks the person, and it waits for the answer. Only for the first-launch choice's questions
    /// (`AccessModel`), on the person's choice.
    public var canOpenFolder: @Sendable (String) -> Bool = { p in
        let fd = open(p, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        if fd >= 0 { close(fd); return true }
        return false
    }
    /// The first-launch choice and macOS's answers for Desktop, Documents and Downloads (SPEC section 8).
    public var access: AccessStore = .memory()
    /// Quits the app and opens it again, for when macOS gives full access only after a relaunch. Only ever on the
    /// person's press.
    public var relaunch: @Sendable () -> Void = {}
    /// Small choices remembered between launches, such as the detail level of a page.
    public var flags: FlagStore = .memory()
    /// The Settings switch "Keep removed things for 7 days", off by default (the owner, 2026-12-05). Off: a clean frees
    /// the space at once (`CleanEngine.runAndFree`). On: it holds what it removed for 7 days, to be put back.
    public var keepsRemoved: Bool {
        get { prefs.get(Prefs.keepRemoved) }
        nonmutating set { prefs.set(Prefs.keepRemoved, newValue) }
    }
    /// The person's preferences (`Prefs` in the core): the app's own, or in memory for tests, renders and dummy mode.
    public var prefs: PreferenceStore = .memory()
    /// Settings: deletes the saved Map, and with `alsoFiles` the saved Files read too ("Forget what was scanned").
    /// Nothing else.
    public var forgetScans: @Sendable (_ alsoFiles: Bool) -> Void = { _ in }
    public var denyList: DenyList?
    /// True when iCloud keeps a folder (Desktop and Documents in iCloud Drive, for example). Reads one attribute.
    public var isCloudFolder: @Sendable (String) -> Bool = { _ in false }
    /// When Spotlight last saw a file opened in an app.
    public var lastOpened: @Sendable (String) -> Date? = { _ in nil }
    public var offerCounter: OfferCounting = MemoryOfferCounter()
    /// Where oort is installed, through Launch Services. Nil when it is not.
    public var oortAppURL: @Sendable () -> URL? = { nil }
    public func oortInstalled() -> Bool { oortAppURL() != nil }
    /// Opens a web address or an app. Only ever on the person's press.
    public var openURL: @Sendable (URL) -> Void = { _ in }

    // Apps.
    /// Lists the apps with what belongs to each, and leftovers of removed apps. Read-only.
    public var appsReport: @Sendable () throws -> AppsReport = { throw CocoaError(.featureUnsupported) }
    /// The same read, telling what it found as it goes (`AppsReader.Progress`), so the page shows the apps by name
    /// before every size is in. Nil: the page waits for `appsReport`.
    public var appsReading: (@Sendable (_ progress: @escaping @Sendable (AppsReader.Progress) -> Void) throws -> AppsReport)? = nil
    /// The Apps read saved by the last run's read (`SavedAppsRead`), shown at launch with its age. Nil when none was
    /// saved or "Keep the saved Map" is off.
    public var savedApps: @Sendable () -> SavedAppsRead? = { nil }
    /// Saves the Apps read for the next launch, under the same switch as Junk's.
    public var saveApps: @Sendable (SavedAppsRead) -> Void = { _ in }
    /// The Apps tab's removal engine. With `create` false it returns nil when nothing was ever held.
    public var appsEngine: @Sendable (_ create: Bool) throws -> (any CleanEngine)? = { _ in nil }
    /// What starts at login or runs in the background, for the apps the Apps tab read (`BackgroundReader`). Read only
    /// when the person opens it or an app's page; nothing at launch.
    public var backgroundReport: @Sendable (_ apps: [AppBundle]) -> BackgroundReport = { _ in BackgroundReport(rulesVersion: nil, items: [], seconds: 0) }
    /// Turns the person's own launch agents off and on, and stops a removed app's agent before it is removed. Nil:
    /// nothing is offered but Login Items in System Settings.
    public var backgroundControl: (any BackgroundControlling)? = nil
    /// Shows a path in the Finder. Only ever on the person's press.
    public var reveal: @Sendable (String) -> Void = { _ in }
    /// The app with this bundle id on this Mac, or nil. Junk's Review asks it for the browsers whose history is
    /// cleared in the browser itself (Safari, Firefox, Zen); opening one goes through `openURL`.
    public var appURL: @Sendable (String) -> URL? = { _ in nil }

    // Tune up (TuneUpModel.swift).
    /// Runs a Tune up task. Nil: nothing runs, and a press says so. Only `TuneUpModel.press`, from a button in the
    /// window, calls it.
    public var tuneUp: (any TuneUpRunning)? = nil
    /// Tune up's words (maintenance.json). Loaded when Tune up opens, never at launch. A throw offers nothing.
    public var maintenance: @Sendable () throws -> MaintenanceList = { try MaintenanceLoader.loadBundled() }

    /// The person's keep and skip lists (SPEC section 3, rule 11), changed only in Settings.
    public var personalLists: PersonalListsStore = .memory()
    /// The menu bar part's login item (MenuAgentControl.swift). Touched only from Settings' switch.
    public var menuAgent: MenuAgentControl = .memory()
    /// Where the app saves the small summary the menu bar part reads (`MenuSummary`), or nil to save none.
    public var menuSummaryPath: String?

    /// A plan without what the person keeps. Lists that cannot be read leave an empty plan: nothing is removed.
    public func keeping(_ plan: CleanPlan) -> CleanPlan {
        guard let l = try? personalLists.load() else {
            var p = plan; p.items = []; p.commands = []
            return p
        }
        return plan.keeping(l, rules: rules)
    }

    public init(home: String, rules: RuleSet, overview: @escaping @Sendable () throws -> Overview,
                junkReport: @escaping @Sendable () throws -> JunkReport,
                privateSizes: @escaping @Sendable ([String]) -> [String: Int64?],
                freesReadings: (@Sendable ([String]) -> [String: PrivateSize.Reading?])? = nil,
                engine: @escaping @Sendable (Bool) throws -> (any CleanEngine)?,
                now: @escaping @Sendable () -> Date = { Date() },
                openSettings: @escaping @Sendable (URL) -> Void,
                overviewWithFolders: (@Sendable () throws -> (Overview, MapFolders?))? = nil,
                freeSpace: @escaping @Sendable () -> Int64? = { nil },
                session: (@Sendable (_ savedOnly: Bool) -> any OverviewSource)? = nil) {
        self.home = home; self.rules = rules; self.overview = overview; self.junkReport = junkReport; self.privateSizes = privateSizes
        self.freesReadings = freesReadings ?? { paths in privateSizes(paths).mapValues { $0.map { PrivateSize.Reading(frees: $0) } } }
        self.engine = engine; self.now = now; self.openSettings = openSettings
        self.overviewWithFolders = overviewWithFolders; self.freeSpace = freeSpace; self.session = session
    }

    /// The Full Disk Access pane of System Settings.
    public static let fullDiskAccessURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!

    /// The Files and Folders pane of System Settings, where a refused folder can be allowed later.
    public static let filesAndFoldersURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!

    /// Login Items & Extensions in System Settings.
    public static let loginItemsURL = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!

    /// This user's real home folder, from the user database.
    public static var userHome: String {
        guard let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir else { return "" }
        return String(decoding: UnsafeRawBufferPointer(start: dir, count: strlen(dir)), as: UTF8.self)
    }

    /// The runner for owner commands: a real one only for this user's real home folder.
    public static func ownerCommandRunner(home: String) -> CommandRunner {
        home == userHome && !home.isEmpty ? ProcessCommandRunner() : RefusingCommandRunner()
    }

    /// The services of the real app on this Mac. Owner commands (such as `xcrun simctl delete unavailable`) act on
    /// the whole Mac, not on a folder, so they run only when `home` is this user's real home folder. For any other
    /// home, a test's or the renderer's temporary one, they are refused.
    ///
    /// Where it writes is injected (decided 2026-12-05): `support` is the home folder whose
    /// `Library/Application Support/<app folder>` holds the saved reads, the agents' share and proposals (the app's
    /// own home unless given), and `preferences` says whether choices are kept in the app's preferences or in memory.
    /// The renderer and tests give a temporary `support` and `.memory`, so they never write this Mac's `~/Library`;
    /// `RealHomeGuard` stops them if anything still tries.
    public enum Preferences: Sendable { case app, memory }

    public static func live(home: String = NSHomeDirectory(), support: String? = nil, preferences: Preferences = .app,
                            openSettings: @escaping @Sendable (URL) -> Void) throws -> Services {
        let rules = try RuleLoader.loadBundled()
        let deny = try DenyList.loadBundled()
        let ownerCommands = ownerCommandRunner(home: home)
        let supportHome = support ?? home
        let inMemory = preferences == .memory
        let prefStore: PreferenceStore = inMemory ? .memory() : .app
        let access: AccessStore = inMemory ? .memory() : .preferences
        let personal: PersonalListsStore = inMemory ? .memory() : .preferences()
        // The journal of cleans (SPEC section 10), in the app's own folder, beside the holding folder.
        let journal = CleanJournal(folder: CleanJournal.folder(home: supportHome))
        // Every engine reads the same lists as the screens, and writes the same journal.
        @Sendable func withLists(_ e: RemovalEnvironment) -> RemovalEnvironment {
            var e = e; e.personal = personal; e.journal = journal; return e
        }
        let read: @Sendable () throws -> (Overview, MapFolders?) = {
            let volume = try VolumeFacts.read(path: home)
            // The home folder as the scan sees it: on the data volume it sits under the volume's mount point.
            let root = volume.mountPoint
            let homeInScan = root == "/" || home.hasPrefix(root + "/") ? home : root + home
            var opts = ScanOptions()
            let fda = ProtectedPlaces.fullDiskAccessGranted()
            opts.avoid = ProtectedPlaces.toAvoid(home: homeInScan, fullDiskAccess: fda, allowed: access.load().allowed)
            // The person's skip list: never read. Lists that cannot be read stop the read.
            opts.avoid += try personal.load().avoidPaths(scanRoot: root)
            opts.enterLibraries = fda
            log.info("overview: full disk access \(fda, privacy: .public), \(opts.avoid.count, privacy: .public) places avoided, root \(root, privacy: .private)")
            let scan = Scanner(options: opts).scan(root)
            let o = OverviewReader.build(home: home, volume: volume, scan: scan, skipped: (try? personal.load())?.skip ?? [],
                                         fullDiskAccess: fda)
            // The Map's folders, read while the index is in memory; the index is dropped after this.
            let folders = scan.index.map { MapFolders.read(index: $0, home: home, holdingFolder: EngineConfiguration.holdingFolder(home: home)) }
            return (o, folders)
        }
        @Sendable func matcher() throws -> Matcher {
            var m = Matcher(rules: rules, denyList: deny, home: home, liveState: ProcessSnapshot.take(),
                            runner: ProcessCommandRunner())
            // Rule scans never enter the places of Photos, Music and TV, nor a library package (SPEC section 8).
            m.avoid = ProtectedPlaces.toAvoidForRules(home: home, fullDiskAccess: ProtectedPlaces.fullDiskAccessGranted(),
                                                      allowed: access.load().allowed)
            m.enterLibraries = false
            m.personal = try personal.load()
            log.info("junk: \(m.avoid.count, privacy: .public) places avoided")
            return m
        }
        var s = Services(
            home: home, rules: rules,
            overview: { try read().0 },
            junkReport: { try matcher().report() },
            privateSizes: { PrivateSize.read(paths: $0) },
            freesReadings: { PrivateSize.readings(paths: $0) },
            engine: { create -> (any CleanEngine)? in
                let holding = EngineConfiguration.holdingFolder(home: home)
                if create {
                    try EngineConfiguration.makeHoldingFolder(home: home)
                } else if !FileManager.default.fileExists(atPath: holding) {
                    return nil
                }
                return try RemovalEngine(withLists(EngineConfiguration.environment(
                    home: home, rules: rules, denyList: deny, liveState: ProcessSnapshot.take(),
                    runner: ownerCommands)))
            },
            openSettings: openSettings,
            overviewWithFolders: read,
            freeSpace: { try? VolumeFacts.read(path: home).available },
            session: { savedOnly -> any OverviewSource in
                let s = OverviewSession(home: home, store: IndexStore.standard(home: supportHome))
                // A first-ever walk's sizes reach the Map about six times a second (docs/DESIGN.md section 4, "A scan").
                s.progressInterval = OverviewSession.pageInterval
                // Settings' "Keep the saved Map" off: nothing is saved or read back, from the moment it is turned off.
                s.keepsSaved = { prefStore.get(Prefs.keepSavedMap) }
                s.savedOnly = savedOnly
                // No live follow of file changes, in either mode: the session ends with its result (2026-12-07).
                s.watchChanges = false
                s.allowedPlaces = access.load().allowed
                // The skip list is not entered. If it cannot be read, nothing of the home folder is.
                s.extraAvoid = (try? personal.load())?.skip ?? [home]
                let holding = EngineConfiguration.holdingFolder(home: home)
                // The Map's folders, made while the index is in memory and saved for the next launch.
                s.summarize = { idx in MapFolders.read(index: idx, home: home, holdingFolder: holding).encoded() }
                return s
            })
        s.junkReading = { event in try matcher().report(onEvent: event) }
        s.fullDiskAccess = { ProtectedPlaces.fullDiskAccessGranted() }
        s.capacity = { try? VolumeFacts.read(path: home).totalCapacity }
        // Junk's last read, beside the saved Map in the index folder, under the same switch.
        let indexStore = IndexStore.standard(home: supportHome)
        s.savedJunk = { prefStore.get(Prefs.keepSavedMap) ? SavedJunkRead.load(indexFolder: indexStore.directory) : nil }
        s.saveJunk = { r in
            guard prefStore.get(Prefs.keepSavedMap) else { return }
            try? indexStore.saveJSON(r, name: SavedJunkRead.name)
        }
        // When each tool's own cleanup last ran, in the app's own folder: not a scan, so not under that switch, and
        // "Forget what was scanned" keeps it.
        let appFolder = supportHome + "/" + AppSupport.relative
        s.toolRuns = { ToolRuns.load(folder: appFolder) }
        s.saveToolRuns = { r in try? r.save(folder: appFolder) }
        s.snapshots = { PrivateSize.snapshots(forPath: $0, maxAge: 1) }
        s.access = access
        s.filesStorePath = FilesIndex.storePath(home: supportHome)
        s.filesEngine = { roots, create -> (any CleanEngine)? in
            let holding = EngineConfiguration.holdingFolder(home: home)
            if create {
                try EngineConfiguration.makeHoldingFolder(home: home)
            } else if !FileManager.default.fileExists(atPath: holding) {
                return nil
            }
            return try RemovalEngine(withLists(EngineConfiguration.filesEnvironment(roots: roots, home: home, rules: rules, denyList: deny,
                                                                                    liveState: ProcessSnapshot.take())))
        }
        // The folders the Overview's lists read are written for `oortclean mcp` too, so an agent reads only those.
        let share = AgentShare(home: supportHome)
        s.shareReadFolders = { v in try? share.writeReadFolders(v) }
        s.homeFolders = {
            ((try? FileManager.default.contentsOfDirectory(atPath: home)) ?? []).sorted().compactMap { n in
                var st = stat()
                let p = home + "/" + n
                return lstat(p, &st) == 0 && st.st_mode & S_IFMT == S_IFDIR ? p : nil
            }
        }
        s.personalLists = personal
        s.filesRead = { roots, o in
            var o = o
            // The skip list is not entered; if it cannot be read, nothing is.
            o.avoid += (try? personal.load())?.skip ?? roots
            return FilesScanner(options: o).scan(roots)
        }
        s.findDuplicates = { idx, cancel in
            var f = DuplicateFinder(home: home, denyList: deny)
            f.minSize = max(f.minSize, Int64(prefStore.get(Prefs.duplicatesMinMB)) << 20)
            return f.find(in: idx, cancellation: cancel)
        }
        s.flags = inMemory ? .memory() : .preferences
        s.prefs = prefStore
        let filesStore = s.filesStorePath
        s.forgetScans = { alsoFiles in
            let index = IndexStore.standard(home: supportHome)
            // Never this Mac's real ~/Library from a test or a render (RealHomeGuard).
            guard (try? RealHomeGuard.check(index.directory)) != nil else { return }
            index.removeAll()
            // The menu bar part's summary is a saved read too.
            unlink(supportHome + "/" + AppSupport.relative + "/" + MenuSummary.fileName)
            if alsoFiles, let filesStore { unlink(filesStore) }
        }
        s.denyList = deny
        s.isCloudFolder = { p in
            let v = try? URL(fileURLWithPath: p).resourceValues(forKeys: [.isUbiquitousItemKey])
            return v?.isUbiquitousItem ?? false
        }
        s.lastOpened = { LastOpened.read($0) }
        s.offerCounter = inMemory ? MemoryOfferCounter() : LocalOfferCounter()
        s.oortAppURL = { OortOffer.installedURL() }
        s.menuAgent = inMemory ? .memory() : .live(appBundleId: Bundle.main.bundleIdentifier ?? Prefs.appDomain)
        s.menuSummaryPath = supportHome + "/" + AppSupport.relative + "/" + MenuSummary.fileName
        s.openURL = openSettings
        let appRules = try AppRuleLoader.loadBundled()
        // Folder sizes of the last Apps read, used again where the event history shows no change.
        let appSizes = AppSizeCache(file: inMemory ? nil : supportHome + "/" + AppSupport.relative + "/" + AppSizeCache.fileName)
        @Sendable func appsReader() throws -> AppsReader {
            var r = LaunchServicesLookup.reader(rules: appRules, home: home, fullDiskAccess: ProtectedPlaces.fullDiskAccessGranted())
            r.personal = try personal.load()
            r.sizeCache = appSizes
            return r
        }
        s.appsReport = { try appsReader().read() }
        s.appsReading = { progress in try appsReader().read(progress: progress) }
        // The last Apps read, beside Junk's in the index folder, under the same switch; "Forget what was scanned"
        // removes it with the rest of that folder.
        s.savedApps = { prefStore.get(Prefs.keepSavedMap) ? SavedAppsRead.load(indexFolder: indexStore.directory) : nil }
        s.saveApps = { r in
            guard prefStore.get(Prefs.keepSavedMap) else { return }
            try? indexStore.saveJSON(r, name: SavedAppsRead.name)
        }
        // launchctl acts on this user's session, not on a folder: only for the real home folder, never from a test, a
        // render or the Dev build's dummy mode.
        let control = BackgroundControl(home: home, runner: RealHomeGuard.isTestProcess || RealHomeGuard.mode != .off ? RefusingCommandRunner() : ownerCommandRunner(home: home))
        s.backgroundControl = control
        s.backgroundReport = { apps in
            var r = BackgroundReader.live(home: home, rules: appRules, apps: apps)
            r.disabledLabels = control.disabledLabels()
            return r.read()
        }
        s.appsEngine = { create -> (any CleanEngine)? in
            let holding = EngineConfiguration.holdingFolder(home: home)
            if create {
                try EngineConfiguration.makeHoldingFolder(home: home)
            } else if !FileManager.default.fileExists(atPath: holding) {
                return nil
            }
            return try RemovalEngine(withLists(AppsRemoval.environment(home: home, rules: rules, appRules: appRules, denyList: deny,
                                                                      liveState: ProcessSnapshot.take(), holding: holding)))
        }
        // Tune up's tools act on the whole Mac, not on a folder: only for the real home folder, never from a test, a
        // render or the Dev build's dummy mode.
        s.tuneUp = RealHomeGuard.isTestProcess || RealHomeGuard.mode != .off || home != userHome ? nil : TuneUpRunner(journal: journal)
        s.appURL = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
        s.reveal = { p in
            DispatchQueue.main.async { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)]) }
        }
        return s
    }
}

/// A runner that runs nothing. Every call fails.
public struct RefusingCommandRunner: CommandRunner {
    public struct Refused: Error, CustomStringConvertible {
        public var description: String { "Owner commands run only for this user's real home folder." }
    }
    public init() {}
    public func run(executable: String, arguments: [String], environment: [String: String]) throws -> CommandResult {
        throw Refused()
    }
}
