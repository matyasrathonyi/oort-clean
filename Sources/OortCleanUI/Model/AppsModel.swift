// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation
import Observation
import OortCleanCore

/// The Apps tab: apps by their true size, what belongs to each by evidence, and leftovers of removed apps. A
/// removal runs through the same engine, holding folder and question as Junk and Files (SPEC section 3 rule 8).
@MainActor @Observable
public final class AppsModel: CleanFlow {
    public enum Phase: Equatable { case idle, scanning, ready, failed(String) }
    public enum Sort: String, CaseIterable, Sendable { case size, name, lastUsed }

    public private(set) var phase: Phase = .idle
    public private(set) var report: AppsReport?
    /// The app whose page is open, by its path. Nil: the grid.
    /// The app's tile (its path) under the pointer (or focused, or rested on), for the detail line under the picture. Set only when
    /// it changes, so the line is drawn again only then.
    public var hovered: String?
    public var open: String?
    /// The leftovers of removed apps are open in the pane.
    public var leftoversOpen = false
    /// What runs in the background is open in the pane.
    public var backgroundOpen = false
    /// The background item whose page is open, by its path. Nil: the blocks.
    public var backgroundItemOpen: String?
    /// The background block under the pointer (or focused), for the detail line.
    public var backgroundHovered: String?
    /// What starts at login or runs in the background. Read when the person first opens it or an app's page.
    public private(set) var background: BackgroundReport?
    public private(set) var backgroundReading = false
    /// Ticked parts of the open app, by part id. Set to what is ticked by default when an app is opened.
    public var ticked: Set<String> = []
    /// Ticked leftovers, by part id. Nothing is ticked by default.
    public var leftoverTicked: Set<String> = []
    public var search = ""
    /// Command-F asks the search field for the cursor; the field takes it and sets this back (AppCommands.swift).
    public var wantsSearchFocus = false
    public var sort: Sort = .size
    public var step: JunkModel.Step = .none
    /// True while and after a clean that frees its space at once (the Settings switch, read when the clean starts).
    public private(set) var freesAtOnce = true
    public private(set) var held: [HeldClean] = []
    /// What removing each part gives back, by path, read when an app's page opens.
    public private(set) var privateBytes: [String: Int64] = [:]
    /// Parts with hard-linked files whose other names stay outside them (`PrivateSize.Reading`), by path.
    public private(set) var heldByOtherNames: [String: Int64] = [:]
    /// What removing each part gives back once macOS removes the local snapshots that hold it, beyond what it frees
    /// at once (`PrivateSize.Reading.heldBySnapshots`), by path.
    public private(set) var heldBySnapshots: [String: Int64] = [:]
    /// What a snapshot another app made holds of each part, by path (`PrivateSize.Reading.heldByOtherSnapshots`). Such
    /// a part is not ticked by default.
    public private(set) var heldByOtherSnapshots: [String: Int64] = [:]
    /// The volume's snapshots as each part's reading saw them, by path, checked again at clean time.
    public private(set) var snapshotsSeen: [String: SnapshotState] = [:]
    public private(set) var lastUsed: [String: Date] = [:]
    /// The app being removed, so its tile can fold away in the pane.
    public private(set) var removing: AppEntry?
    public private(set) var message: String?

    public let services: Services
    public var home: String { services.home }
    public var detail: Bool = false { didSet { if detail != oldValue { services.flags.save(Self.detailKey, detail) } } }
    static let detailKey = "OortCleanAppsDetail"

    public init(services: Services) { self.services = services; detail = services.flags.load(Self.detailKey) }

    // MARK: reading

    /// Whether the tab reads the apps when it is first shown: with Settings' "Scan when oort clean opens" on, or
    /// once the person asked for a scan. Off (the default), the tab shows its state before a scan until then.
    public var readsWhenShown = true

    /// Set while the read shown is the one saved by an earlier run (`SavedAppsRead`): shown with its age, never
    /// removed from (a removal reads the apps again first). Nil once the apps were read in this run.
    public private(set) var savedAt: Date?
    /// True while the first read of this run lists the apps before their sizes are in: the grid shows them by name,
    /// each tile's size coming in when that app's is final (`knownSize`), and settles into size order once when the
    /// read ends. Nothing on a filling grid can be pressed or removed.
    public private(set) var filling = false
    /// The true sizes known while filling, by app path. Each is final: every part of that app is sized.
    public private(set) var sizesIn: [String: Int64] = [:]
    /// How far a read is (docs/DESIGN.md section 4, "A scan"): the apps whose size is final out of the apps listed. Both
    /// zero until the apps are listed, and when no read runs.
    public private(set) var appsSized = 0
    public private(set) var appsListed = 0
    /// When the apps shown were read in this run, for what is saved. Nil for an earlier run's read.
    private var readAt: Date?
    /// The read running now, so a second call waits for it instead of reading twice.
    private var reading: Task<Void, Never>?

    public func appear() async {
        guard readsWhenShown, phase != .scanning else { return }
        // Nothing read in this run yet: nothing at all, or only an earlier run's read, which is read again behind it.
        if phase == .idle || savedAt != nil { await scan() }
    }

    /// At launch: the Apps read saved by an earlier run, shown at once with its age (`AppModel.start`). Reads nothing
    /// of the disk. What the keep list now holds is shown kept; what the skip list holds is left out.
    public func showSaved() {
        guard phase == .idle, report == nil, let saved = services.savedApps(), let lists = try? services.personalLists.load() else { return }
        var r = saved.report
        func now(_ p: AppPart) -> AppPart? {
            if lists.isSkipped(p.path) { return nil }
            var p = p
            if lists.protecting(p.path) != nil { p.removable = false; p.tickedByDefault = false; p.note = "On your keep list." }
            return p
        }
        r.apps = r.apps.compactMap { a in
            var a = a
            guard let b = a.parts.first.flatMap(now) else { return nil }
            a.parts = [b] + a.parts.dropFirst().compactMap(now)
            return a
        }
        r.leftovers = r.leftovers.compactMap { l in var l = l; l.parts = l.parts.compactMap(now); return l.parts.isEmpty ? nil : l }
        apply(r)
        savedAt = Date(timeIntervalSince1970: saved.scannedAt)
        // What the fresh read showed of each app, kept with it: the tiles' help says the same before and after a relaunch.
        let paths = Set(r.apps.map(\.bundle.path))
        lastUsed = (saved.lastUsed ?? [:]).filter { paths.contains($0.key) }.mapValues { Date(timeIntervalSince1970: $0) }
    }

    public func scan() async {
        if let r = reading { await r.value; return }
        let t = Task { await read() }
        reading = t
        await t.value
        reading = nil
    }

    private func read() async {
        phase = .scanning
        appsSized = 0; appsListed = 0
        let result: Result<AppsReport, Error>
        if let reading = services.appsReading {
            // The first read of this run with nothing to show: the apps by name at once, each size as it is final.
            let fills = report == nil
            let (stream, feed) = AsyncStream.makeStream(of: Heard.self, bufferingPolicy: .unbounded)
            let count = HowFar()
            let work = Task.detached(priority: .userInitiated) { () -> Result<AppsReport, Error> in
                defer { feed.finish() }
                return Result {
                    try reading { p in
                        // The grid that fills hears every app, as before; a read behind a grid already shown hears only
                        // how far it is, in fiftieths, so the page hears it at most about 50 times (no timer).
                        if fills { feed.yield(.event(p)) } else if let c = count.step(p) { feed.yield(.howFar(sized: c.sized, listed: c.listed)) }
                    }
                }
            }
            for await h in stream {
                switch h {
                case .event(let p): heard(p)
                case .howFar(let sized, let listed): appsSized = sized; appsListed = listed
                }
            }
            result = await work.value
        } else {
            let read = services.appsReport
            result = await Task.detached(priority: .userInitiated) { Result { try read() } }.value
        }
        let listedOnly = filling
        filling = false
        sizesIn = [:]
        appsSized = 0; appsListed = 0
        switch result {
        case .success(let r):
            apply(r)
            savedAt = nil
            readAt = services.now()
        case .failure(let e):
            // A failed read shows no figure from an earlier run's, and no list without its sizes.
            if savedAt != nil || listedOnly { report = nil; savedAt = nil }
            phase = .failed("\(e)")
        }
        // The rest is read side by side; the grid already shows the read.
        let paths = report?.apps.map(\.bundle.path) ?? []
        let last = services.lastOpened
        async let dates = Task.detached { Dictionary(uniqueKeysWithValues: paths.compactMap { p in last(p).map { (p, $0) } }) }.value
        async let bg: Void = backgroundAgain()
        async let held: Void = loadHeld()
        lastUsed = await dates
        // Saved once the read is whole, with when each app was last opened (`SavedAppsRead.lastUsed`).
        if case .success = result { save() }
        _ = await (bg, held)
    }

    /// Reads what runs in the background again only when it was read before: its apps and leftovers follow the read.
    private func backgroundAgain() async { if background != nil { await readBackground() } }

    /// What the read in progress tells, while the grid fills.
    private func heard(_ p: AppsReader.Progress) {
        guard phase == .scanning else { return }
        switch p {
        case .listed(let bundles):
            guard report == nil else { return }
            let apps = bundles.map { b in
                AppEntry(bundle: b, parts: [], running: false, notRemovable: nil)
            }.sorted { $0.bundle.name.localizedStandardCompare($1.bundle.name) == .orderedAscending }
            report = AppsReport(rulesVersion: "", home: home, apps: apps, leftovers: [], unseen: [], fullDiskAccess: false, seconds: 0)
            filling = true
            appsListed = apps.count
        case .sized(let path, let bytes):
            if filling {
                sizesIn[path] = bytes
                appsSized = min(appsListed, sizesIn.count)
            }
        }
    }

    /// What a read hands the page: an event for the grid that fills, or only how far a read behind a shown grid is.
    enum Heard: Sendable {
        case event(AppsReader.Progress)
        case howFar(sized: Int, listed: Int)
    }

    /// Counts a read behind a shown grid on the read's own threads, and says how far it is only when that moved by a
    /// fiftieth or reached the end.
    final class HowFar: @unchecked Sendable {
        private let lock = NSLock()
        private var listed = 0, sized = 0, told = -1
        func step(_ p: AppsReader.Progress) -> (sized: Int, listed: Int)? {
            lock.lock(); defer { lock.unlock() }
            switch p {
            case .listed(let b): listed = b.count
            case .sized: sized = min(listed, sized + 1)
            }
            guard listed > 0 else { return nil }
            let fiftieth = sized * 50 / listed
            guard fiftieth != told else { return nil }
            told = fiftieth
            return (sized, listed)
        }
    }

    /// How far a read of the apps is, from 0 to 1: the apps whose size is final out of the apps listed. Nil when no
    /// read runs (docs/DESIGN.md section 4, "A scan").
    public var readFraction: Double? {
        guard phase == .scanning else { return nil }
        guard appsListed > 0 else { return 0 }
        return min(1, Double(appsSized) / Double(appsListed))
    }

    /// A whole read is shown, with what it offers (Details, "Runs in the background"): a read of this run, or an
    /// earlier one while it is read again behind it. Not while the first read fills the grid.
    public var showsRead: Bool { phase == .ready || (phase == .scanning && report != nil && !filling) }
    /// Whether the page's "Look again" can read now: not while the apps are read, nor while a removal runs.
    public var canLookAgain: Bool { phase != .scanning && step == .none }

    /// An app's true size as the grid may show it: final, or nil while the grid fills and its size is not in yet.
    public func knownSize(_ a: AppEntry) -> Int64? { filling ? sizesIn[a.bundle.path] : a.trueSize }

    /// Saves the read shown for the next launch (`Services.saveApps`), off the main thread.
    private func save() {
        guard let r = report, let at = readAt else { return }
        let saved = SavedAppsRead(scannedAt: at.timeIntervalSince1970, report: r, lastUsed: lastUsed.mapValues(\.timeIntervalSince1970))
        let write = services.saveApps
        Task.detached(priority: .utility) { write(saved) }
    }

    /// Sets a report directly. Used by `scan`, tests and the offscreen renderer.
    public func apply(_ r: AppsReport) {
        let before = openApp
        report = r
        phase = .ready
        message = nil
        let ids = Set(r.leftovers.flatMap { $0.parts.map(\.id) })
        leftoverTicked = leftoverTicked.intersection(ids)
        if let o = open, let a = r.apps.first(where: { $0.id == o }) {
            // What the person chose stays chosen. A part that has just become removable (the app was quit) gets its
            // default tick, as when the page opened.
            let was = Set(before?.parts.filter(\.removable).map(\.id) ?? [])
            let now = a.parts.filter(\.removable)
            ticked = ticked.intersection(Set(now.map(\.id)))
                .union(now.filter { $0.tickedByDefault && !was.contains($0.id) }.map(\.id))
        } else if open != nil, step == .none {
            open = nil
        }
    }

    // MARK: what is shown

    /// Every app, largest true size first.
    public var apps: [AppEntry] { report?.apps ?? [] }

    /// The apps the grid shows: all of them, or in Details, those that match the search, in the chosen order.
    public var shown: [AppEntry] {
        var a = apps
        guard detail else { return a }
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        if !q.isEmpty { a = a.filter { $0.bundle.name.lowercased().contains(q) || $0.bundle.bundleId.lowercased().contains(q) } }
        switch sort {
        case .size: break
        case .name: a.sort { $0.bundle.name.localizedStandardCompare($1.bundle.name) == .orderedAscending }
        case .lastUsed: a.sort { (lastUsed[$0.bundle.path] ?? .distantPast) < (lastUsed[$1.bundle.path] ?? .distantPast) }
        }
        return a
    }

    /// The one headline: what every app takes with what belongs to it. The tiles add up to it.
    public var total: Int64 { apps.reduce(0) { $0 + $1.trueSize } }

    public var leftovers: [Leftover] { report?.leftovers ?? [] }
    /// What removed apps left, as the sum of their rows as shown (`Format.total`): the leftovers' figure and the
    /// Apps page's "Review leftovers" say what a person adds up from the list.
    public var leftoverBytes: Int64 { Format.total(leftovers.map(\.allocated)) }

    public var openApp: AppEntry? { open.flatMap { o in apps.first { $0.id == o } } }

    /// What removing a part gives back at once: its private size when read, else its allocated size.
    public func frees(_ p: AppPart) -> Int64 { privateBytes[p.path] ?? p.allocated }

    /// What removing a part gives back once macOS removes the local snapshots that hold it, beyond `frees`.
    public func later(_ p: AppPart) -> Int64 { heldBySnapshots[p.path] ?? 0 }

    /// A part's figure: what it frees at once plus what it frees once macOS removes its snapshots.
    public func upTo(_ p: AppPart) -> Int64 { frees(p) + later(p) }

    /// The sentence a part shows when it frees nothing because another name of its file stays elsewhere.
    public func otherNameNote(_ p: AppPart) -> String? {
        privateBytes[p.path] == 0 && heldByOtherNames[p.path] != nil ? JunkModel.otherNameStays : nil
    }

    /// The sentence under a part's figure: another name stays, or a local snapshot holds part of it (both figures).
    public func freesNote(_ p: AppPart) -> String? {
        if heldByOtherSnapshots[p.path] != nil { return JunkModel.otherSnapshotLine(now: frees(p)) }
        if later(p) > 0 { return JunkModel.snapshotLine(now: frees(p), upTo: upTo(p)) }
        return otherNameNote(p)
    }

    /// What removing the ticked parts of the open app gives back, at once and once macOS removes their snapshots.
    public var tickedFrees: Int64 {
        guard let a = openApp else { return 0 }
        return a.parts.filter { ticked.contains($0.id) }.reduce(0) { $0 + upTo($1) }
    }

    /// The part of `tickedFrees` that comes back only once macOS removes the snapshots that hold it.
    public var tickedLater: Int64 {
        guard let a = openApp else { return 0 }
        return a.parts.filter { ticked.contains($0.id) }.reduce(0) { $0 + later($1) }
    }

    public var leftoverTickedFrees: Int64 {
        leftovers.flatMap(\.parts).filter { leftoverTicked.contains($0.id) }.reduce(0) { $0 + upTo($1) }
    }

    /// What the ticked parts of the open app free, as the sum of their rows as shown: the page's figure and its
    /// button, which equal what a person adds up from the rows (`Format.total`).
    public var tickedShown: Int64 {
        guard let a = openApp else { return 0 }
        return Format.total(a.parts.filter { ticked.contains($0.id) }.map(upTo))
    }

    /// What the ticked leftovers free, as the sum of their rows as shown: the leftovers' button.
    public var leftoverTickedShown: Int64 {
        Format.total(leftovers.flatMap(\.parts).filter { leftoverTicked.contains($0.id) }.map(upTo))
    }

    // MARK: what runs in the background

    /// Opens what runs in the background as a state of the pane, and reads it the first time.
    public func openBackground() async {
        backgroundItemOpen = nil
        backgroundOpen = true
        if background == nil { await readBackground() }
    }

    public func closeBackground() { backgroundOpen = false; backgroundItemOpen = nil; backgroundHovered = nil }

    /// Reads what runs in the background again, for the apps the tab read last.
    public func readBackground() async {
        guard !backgroundReading else { return }
        backgroundReading = true
        let read = services.backgroundReport, bundles = apps.map(\.bundle)
        background = await Task.detached(priority: .userInitiated) { read(bundles) }.value
        backgroundReading = false
    }

    public var backgroundItems: [BackgroundItem] { background?.items ?? [] }

    /// A turn off or on is running.
    public private(set) var backgroundActing = false
    /// What went wrong with the last action on a background item, in plain words. Nil when it went well.
    public private(set) var backgroundMessage: String?

    /// What an item's page offers. Without a control (tests, renders without one), only Login Items.
    public func offer(_ i: BackgroundItem) -> BackgroundOffer {
        let o = BackgroundOffer.offer(i)
        if o == .openLoginItems { return o }
        if o == .remove { return removablePart(i) == nil || services.backgroundControl == nil ? .openLoginItems : .remove }
        // Turning on or off needs to know which it is now.
        return services.backgroundControl == nil || i.turnedOff == nil ? .openLoginItems : o
    }

    /// The part of "Review leftovers" that is this removed app's agent.
    func removablePart(_ i: BackgroundItem) -> AppPart? {
        leftovers.flatMap(\.parts).first { $0.path == i.path && $0.removable && $0.evidence == .launchAgentProgramGone }
    }

    /// The one action of an item's page.
    public func act(_ i: BackgroundItem) async {
        backgroundMessage = nil
        switch offer(i) {
        case .openLoginItems:
            services.openSettings(Services.loginItemsURL)
        case .remove:
            // The exact list first, with "This cannot be undone." unless removed things are kept (SPEC rule 8).
            guard let p = removablePart(i) else { return }
            leftoverTicked = [p.id]
            await askToRemoveLeftovers()
        case .turnOff, .turnOn:
            guard let control = services.backgroundControl, let label = i.label else { return }
            let off = offer(i) == .turnOff, path = i.path
            backgroundActing = true
            let result = await Task.detached { Result { off ? try control.turnOff(path: path, label: label) : try control.turnOn(path: path, label: label) } }.value
            backgroundActing = false
            if case .failure(let e) = result { backgroundMessage = "Nothing was changed. \(e)" }
            await readBackground()
        }
    }

    public var openBackgroundItem: BackgroundItem? { backgroundItemOpen.flatMap { p in backgroundItems.first { $0.path == p } } }

    /// The background items in three sections: left by removed apps first, then those that belong to an installed
    /// app (one app's items side by side, each block with the app's icon), then those tied to no installed app.
    public var backgroundGroups: [BackgroundGroup] {
        var out: [BackgroundGroup] = []
        for i in backgroundItems {
            let key = i.leftover != nil ? BackgroundGroup.leftoverKey : i.appPath != nil ? BackgroundGroup.appsKey : BackgroundGroup.noAppKey
            if let k = out.firstIndex(where: { $0.id == key }) { out[k].items.append(i) } else { out.append(BackgroundGroup(id: key, items: [i])) }
        }
        return out
    }

    /// The installed app a background item belongs to, for its icon.
    public func backgroundApp(_ i: BackgroundItem) -> AppBundle? { i.appPath.flatMap { p in apps.first { $0.bundle.path == p }?.bundle } }

    /// The line an app's page shows about what of it runs in the background, once that was read.
    public func backgroundLine(_ a: AppEntry) -> String? { background?.line(ofApp: a.bundle.path) }

    // MARK: an app's page

    /// Opens an app's page in the pane, with what is ticked by default, and reads what each part would free.
    public func openPage(_ a: AppEntry) async {
        // A filling grid lists the apps without their parts yet.
        guard !filling else { return }
        message = nil
        open = a.id
        ticked = Set(a.parts.filter(\.tickedByDefault).map(\.id))
        let paths = a.parts.map(\.path).filter { privateBytes[$0] == nil }
        let read = services.freesReadings
        let got = await Task.detached { read(paths) }.value
        keep(got)
        // A part a snapshot another app made holds is not ticked by default: its space may never come back by itself.
        if open == a.id { ticked.subtract(a.parts.filter { heldByOtherSnapshots[$0.path] != nil }.map(\.id)) }
        // The page's line about what runs in the background: read once, then known for every page.
        if background == nil { await readBackground() }
    }

    private func keep(_ got: [String: PrivateSize.Reading?]) {
        for (p, v) in got {
            guard let v else { continue }
            privateBytes[p] = v.frees
            if v.heldByOtherNames > 0 { heldByOtherNames[p] = v.heldByOtherNames } else { heldByOtherNames[p] = nil }
            if v.heldBySnapshots > 0 { heldBySnapshots[p] = v.heldBySnapshots } else { heldBySnapshots[p] = nil }
            if v.heldByOtherSnapshots > 0 { heldByOtherSnapshots[p] = v.heldByOtherSnapshots } else { heldByOtherSnapshots[p] = nil }
            snapshotsSeen[p] = v.snapshots
        }
    }

    public func closePage() { open = nil; message = nil }

    public func toggle(_ p: AppPart) {
        guard p.removable else { return }
        if ticked.contains(p.id) { ticked.remove(p.id) } else { ticked.insert(p.id) }
    }

    public func toggleLeftover(_ p: AppPart) {
        guard p.removable else { return }
        if leftoverTicked.contains(p.id) { leftoverTicked.remove(p.id) } else { leftoverTicked.insert(p.id) }
    }

    /// The removed apps whose parts are shown in the leftovers list, by identifier. Nothing is ticked by opening one.
    public var leftoversExpanded: Set<String> = []

    /// How much of a removed app's leftovers is ticked: none, some or all of what can be ticked.
    public func leftoverTick(_ l: Leftover) -> JunkModel.GroupTick {
        let can = l.parts.filter(\.removable)
        let on = can.filter { leftoverTicked.contains($0.id) }.count
        if on == 0 { return .none }
        return on == can.count ? .all : .some
    }

    /// The person's tick for a whole removed app: ticks every part that can be ticked, or unticks them all.
    public func toggleLeftoverApp(_ l: Leftover) {
        let on = leftoverTick(l) != .all
        for p in l.parts where p.removable {
            if on { leftoverTicked.insert(p.id) } else { leftoverTicked.remove(p.id) }
        }
    }

    /// The bytes of a removed app's ticked parts, as found.
    public func leftoverTickedBytes(_ l: Leftover) -> Int64 {
        l.parts.filter { leftoverTicked.contains($0.id) }.reduce(0) { $0 + $1.allocated }
    }

    /// Whether a removed app's parts are shown. A Mac with one removed app shows its parts at once.
    public func leftoverIsOpen(_ l: Leftover) -> Bool {
        leftoversExpanded.contains(l.id) != (leftovers.count == 1)
    }

    public func toggleLeftoverExpanded(_ l: Leftover) {
        if leftoversExpanded.contains(l.id) { leftoversExpanded.remove(l.id) } else { leftoversExpanded.insert(l.id) }
    }

    // MARK: removing

    var cleanVerb: String { "Remove" }

    /// The place of a removed app's launch agent in `app-rules.json`.
    static let leftoverAgentPlace = "app-leftover-agent"

    func reviewSentence(_ plan: CleanPlan) -> String {
        let n = plan.items.count
        if !services.keepsRemoved {
            let what = removing == nil ? "what removed apps left" : "the app and what belongs to it"
            return "\(Format.count(n, "item is", "items are")) deleted for good: \(what). This cannot be undone."
        }
        return "\(Format.count(n, "item moves", "items move")) to Recently removed and \(n == 1 ? "is" : "are") kept 7 days, so you can put \(n == 1 ? "it" : "them") back, unless you free the space. Nothing else is touched."
    }

    public func bytes(of plan: CleanPlan) -> Int64 { plan.upTo }

    /// The review's figure: its rows as shown, added (`Format.total`), so it equals the page's button.
    func reviewFigure(of plan: CleanPlan) -> Int64 {
        Format.total(plan.items.map { ($0.privateBytes ?? $0.allocated) + max(0, $0.heldBySnapshots ?? 0) })
    }

    /// The names and marks the app's page or the leftovers gave the parts on the list, by path, so the review and the
    /// result say "Container" and "Saved windows" as the page did. Set when a list is made.
    private(set) var partLooks: [String: (name: String, mark: OortIcon)] = [:]

    func rowLook(path: String) -> (name: String, mark: OortIcon)? { partLooks[path] }

    private func remember(_ parts: [AppPart]) {
        partLooks = Dictionary(parts.map { ($0.path, (PartRow.name($0), PartLook.mark($0))) }, uniquingKeysWith: { a, _ in a })
    }

    func withSizes(_ items: [PlanItem]) -> [PlanItem] {
        items.map {
            var i = $0; i.privateBytes = privateBytes[i.path]; i.heldBySnapshots = heldBySnapshots[i.path]
            i.heldByOtherSnapshots = heldByOtherSnapshots[i.path]; i.snapshotsSeen = snapshotsSeen[i.path]; return i
        }
    }

    /// The exact list for the open app, before anything moves (SPEC rule 7).
    public func askToRemoveApp() {
        // An earlier run's read is never a basis for a removal: the apps are read again first, and the list is made
        // from what that read still ties to the app, of what is ticked (`apply` keeps the ticks that still apply).
        if savedAt != nil {
            Task { await scan(); if savedAt == nil, openApp != nil { askToRemoveApp() } }
            return
        }
        guard !filling, let a = openApp, a.notRemovable == nil else { return }
        let items = withSizes(AppsRemoval.items(app: a, ticked: ticked))
        guard !items.isEmpty else { return }
        removing = a
        remember(a.parts)
        step = .confirming(plan(items))
    }

    /// The exact list for the ticked leftovers.
    public func askToRemoveLeftovers() async {
        // As for an app: from an earlier run's read, the apps are read again first.
        if savedAt != nil { await scan(); guard savedAt == nil else { return } }
        let items = AppsRemoval.items(leftovers: leftovers, ticked: leftoverTicked)
        guard !items.isEmpty else { return }
        let missing = items.map(\.path).filter { privateBytes[$0] == nil }
        let read = services.freesReadings
        let got = await Task.detached { read(missing) }.value
        keep(got)
        removing = nil
        remember(leftovers.flatMap(\.parts))
        step = .confirming(plan(withSizes(items)))
    }

    func plan(_ items: [PlanItem]) -> CleanPlan {
        services.keeping(CleanPlan(rulesVersion: report?.rulesVersion ?? "", denyListVersion: services.denyList?.listVersion ?? "",
                                   home: home, items: items, commands: []))
    }

    public func cancel() { step = .none; removing = nil }

    /// What the last removal took off the disk, by the Map's category it was in. The Map is read before the removal and
    /// not again after it, so without this the result's disk still counts a removed app in Apps.
    public private(set) var removedByBand: [MapKind: Int64] = [:]

    /// The Map's category of a path, as the Map sorts the folders it reads (`MapAdapter`): the app folders and the
    /// apps' own folders of the Library are Apps, the Library's Developer folder and the home's dot-folders are
    /// Developer, the rest of the Library is System, the rest of the home folder is the person's files.
    static func band(of path: String, home: String) -> MapKind {
        if path.hasPrefix("/Applications/") || path.hasPrefix(home + "/Applications/") { return .apps }
        let library = home + "/Library/"
        if path.hasPrefix(library) {
            let first = path.dropFirst(library.count).split(separator: "/").first.map(String.init) ?? ""
            if first == "Developer" { return .developer }
            return ["Application Support", "Containers", "Group Containers"].contains(first) ? .apps : .system
        }
        if path.hasPrefix(home + "/") {
            let first = path.dropFirst(home.count + 1).split(separator: "/").first.map(String.init) ?? ""
            return first.hasPrefix(".") || first == "Developer" ? .developer : .yourFiles
        }
        return .system
    }

    static func byBand(_ items: [(path: String, bytes: Int64)], home: String) -> [MapKind: Int64] {
        var out: [MapKind: Int64] = [:]
        for i in items { out[band(of: i.path, home: home), default: 0] += max(0, i.bytes) }
        return out
    }

    /// The Map's bands with what the last removal took out of each: all of it once held (the held block stands for
    /// it), or as much as the result has rolled (0 to 1) when it was freed at once.
    func bands(_ bands: [DiskBand], rolled: Double) -> [DiskBand] {
        guard !removedByBand.isEmpty else { return bands }
        let k = freesAtOnce ? min(1, max(0, rolled)) : 1
        return bands.map { b in
            var b = b
            b.bytes = max(0, b.bytes - Int64((Double(removedByBand[b.kind] ?? 0) * k).rounded()))
            return b
        }
    }

    public func confirmClean() async {
        guard case .confirming(let plan) = step else { return }
        removedByBand = [:]
        let frees = !services.keepsRemoved
        freesAtOnce = frees
        step = .cleaning
        // A removed app's agent is stopped before its plist moves. If launchd refuses, nothing is removed. Its program
        // is checked first: an app installed again since the list was shown keeps its agent running.
        let agents = plan.items.filter { $0.ruleId == AppsModel.leftoverAgentPlace }
        if !agents.isEmpty {
            let home = self.home
            let gone = await Task.detached { agents.allSatisfy { BackgroundReader.programStillGone(plist: $0.path, label: $0.evidenceId ?? "", home: home) } }.value
            guard gone else { step = .failed("Nothing was removed. The program of an agent on the list is on this Mac again."); return }
            guard let control = services.backgroundControl else { step = .failed("Nothing was removed. oort clean cannot stop the agent here."); return }
            let stopped = await Task.detached { Result { for a in agents { try control.stop(path: a.path, label: a.evidenceId ?? "") } } }.value
            if case .failure(let e) = stopped { step = .failed("Nothing was removed. \(e)"); return }
        }
        let make = services.appsEngine, snapshots = services.snapshots
        let result = await Task.detached(priority: .userInitiated) { () -> Result<(RemovalReport, [String: Int64]), Error> in
            Result {
                guard let e = try make(true) else { throw CocoaError(.fileNoSuchFile) }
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
            // What left, by the Map's category it was counted in, so the result's disk takes it out of that band.
            removedByBand = Self.byBand(rep.gone.map { ($0.path, shown[$0.path] ?? $0.allocated) }, home: home)
            // What left leaves the report at once, so the grid has no tile for a removed app.
            if var r = report {
                let gone = Set(rep.gone.map(\.path))
                r.apps = r.apps.compactMap { a in
                    if gone.contains(a.bundle.path) { return nil }
                    var a = a; a.parts.removeAll { gone.contains($0.path) }; return a
                }
                r.leftovers = r.leftovers.compactMap { l in
                    var l = l; l.parts.removeAll { gone.contains($0.path) }; return l.parts.isEmpty ? nil : l
                }
                report = r
                leftoverTicked = leftoverTicked.filter { id in r.leftovers.contains { $0.parts.contains { $0.id == id } } }
                // The next launch does not show what left.
                save()
            }
        }
        await loadHeld()
    }

    public func loadHeld() async {
        let make = services.appsEngine, store = services.personalLists
        held = await Task.detached { () -> [HeldClean] in
            guard let e = try? make(false) else { return [] }
            return HeldClean.read(e, kind: .apps, lists: try? store.load())
        }.value
    }

    public func putBack(_ clean: HeldClean, only entry: HeldClean.Entry? = nil) async {
        let make = services.appsEngine, folder = clean.folder
        let only = entry.map { Set([$0.heldName]) }
        let rep = await Task.detached { () -> RemovalReport? in
            (try? make(false))?.putBack(cleanFolder: folder, only: only, mode: .remove)
        }.value
        let notBack = rep?.items.filter { $0.status != .putBack }.count ?? 1
        message = notBack == 0 ? nil : "\(Format.count(notBack, "item was", "items were")) not put back. A put-back never overwrites, and the item stays held."
        await loadHeld()
        await scan()
    }

    public func putBackFromResult(_ clean: HeldClean) async { step = .none; removing = nil; open = nil; await putBack(clean) }

    public func freeNow(_ folder: String, onlyNotDeleted: Bool = false) async {
        step = .freeing
        let wasHeld = held.first { $0.folder == folder }
        let make = services.appsEngine
        let result = await Task.detached { () -> Result<RemovalReport, Error> in
            Result {
                guard let e = try make(false) else { throw CocoaError(.fileNoSuchFile) }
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
        step = .none; removing = nil; open = nil; removedByBand = [:]
        // After removing from an item's page, its page is gone: back to the blocks.
        if let o = backgroundItemOpen, !FileManager.default.fileExists(atPath: o) { backgroundItemOpen = nil }
        await scan()
    }
}

/// One section of background items: what removed apps left, what belongs to an installed app, or what is tied to
/// no installed app.
public struct BackgroundGroup: Identifiable, Equatable {
    public static let leftoverKey = "leftover"
    public static let appsKey = "apps"
    public static let noAppKey = "none"
    public var id: String
    public var items: [BackgroundItem]

    public var title: String {
        switch id {
        case Self.leftoverKey: "Left by removed apps"
        case Self.appsKey: "Belongs to an app"
        default: "Not tied to an installed app"
        }
    }
}
