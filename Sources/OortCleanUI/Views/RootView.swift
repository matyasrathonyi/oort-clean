// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import AppKit
import Observation
import OortCleanCore
import SwiftUI

public enum Tab: String, CaseIterable, Identifiable, Sendable {
    case overview, junk, apps
    public var id: String { rawValue }
    var title: String {
        switch self {
        case .overview: "Overview"
        case .junk: "Junk"
        case .apps: "Apps"
        }
    }
    var symbol: OortIcon {
        switch self {
        case .overview: .drive
        case .junk: .clean
        case .apps: .apps
        }
    }
}

/// Where the window is: one of the three tabs, or Settings, a place of its own at the sidebar's foot.
public enum Place: Hashable, Sendable {
    case tab(Tab)
    case settings
}

/// Where a link (`AppLink`) brings the app: a place, Junk at its top layer ready to clean, from the low-disk
/// reminder's "Clean junk" (docs/MENU-BAR.md): only the ticked rules that rebuild by themselves stay ticked, or the
/// Overview's Details at the list of the person's own files (`files`, Old when there are old files, else Largest).
/// No target cleans, and none gives the Clean or Remove button keyboard focus.
public enum LinkTarget: Hashable, Sendable {
    case place(Place)
    case junkReady
    case files
}

@MainActor @Observable
public final class AppModel {
    public var tab: Tab = .overview
    /// True while Settings is shown. The tab under it stays as it was; pressing a tab, Escape or Back leaves it.
    public var settingsOpen = false
    public var place: Place { settingsOpen ? .settings : .tab(tab) }
    public let overview: OverviewModel
    public let junk: JunkModel
    public let map: MapModel
    public let files: FilesModel
    public let apps: AppsModel
    /// What the app may see, and the first-launch choice (SPEC section 8).
    public let access: AccessModel
    /// "What is in System Data", a state of the Overview (SystemDataModel.swift).
    public let systemData: SystemDataModel
    /// Tune up, a state of the Overview opened from its Details (TuneUpModel.swift).
    public let tuneUp: TuneUpModel
    /// Settings: the preferences and the keep and skip lists (SettingsModel.swift).
    public private(set) var settings: SettingsModel!

    /// The Settings switch "Keep removed things for 7 days" (`Services.keepsRemoved`), off by default.
    public var keepsRemoved: Bool {
        get { keepsRemovedShown }
        set { junk.services.keepsRemoved = newValue; keepsRemovedShown = newValue }
    }
    /// The switch as last read or set, so views that show it follow a change.
    private var keepsRemovedShown = false

    /// True once a scan was asked for in this run: the person pressed Scan, Scan again or Settings' Scan again, or
    /// Settings' "Scan when oort clean opens" is on. Until then nothing of the disk is read (the owner, 2026-12-07);
    /// the volume's free space and size, facts of the file system, are read at any time.
    public private(set) var scanAsked = false

    /// Goes up once a minute while the window shows, so an age said in words ("Scanned 2 hours ago.") follows the clock.
    public internal(set) var minute = 0

    /// Settings' "Scan when oort clean opens", off by default.
    var scansAtOpen: Bool { overview.services.prefs.get(Prefs.scanAtOpen) }

    public init(services: Services) {
        access = AccessModel(services: services)
        overview = OverviewModel(services: services)
        junk = JunkModel(services: services)
        map = MapModel(services: services)
        files = FilesModel(services: services)
        apps = AppsModel(services: services)
        systemData = SystemDataModel(services: services)
        tuneUp = TuneUpModel(services: services)
        wireSystemData()
        keepsRemovedShown = services.keepsRemoved
        let map = map
        overview.onSavedTree = { t in if map.tree == nil { map.set(t, arrival: .instant) } }
        let files = files
        overview.onFirstEverScan = { files.firstLaunch = true }
        // More access is a reason to read again only when a scan was asked for: it starts none by itself.
        access.onGained = { [weak self] in if self?.scanAsked == true { await self?.readAgain() } }
        settings = SettingsModel(app: self)
        apps.readsWhenShown = scansAtOpen
        wireFiles()
    }

    public init(overview: OverviewModel, junk: JunkModel, tab: Tab = .overview) {
        self.overview = overview; self.junk = junk; self.tab = tab
        access = AccessModel(services: overview.services)
        map = MapModel(services: overview.services)
        files = FilesModel(services: overview.services)
        apps = AppsModel(services: overview.services)
        systemData = SystemDataModel(services: overview.services)
        tuneUp = TuneUpModel(services: overview.services)
        wireSystemData()
        keepsRemovedShown = overview.services.keepsRemoved
        settings = SettingsModel(app: self)
        // A model made with a result already read (tests, renders): its scan was asked for.
        scanAsked = overview.overview != nil || junk.phase != .idle
        apps.readsWhenShown = scansAtOpen || scanAsked
        wireFiles()
    }

    /// The lists of the person's own files draw on the Overview's Map and hand "Never Touch This" to Settings.
    private func wireFiles() {
        files.neverTouch = { [weak self] p in self?.neverTouch(p) }
        files.diskTree = { [weak map] in map?.tree }
        files.diskPath = { [weak self] n in self?.overviewPath(n) }
        map.menu = { [weak self] id in self?.overviewMenu(id) ?? .none }
    }

    /// A view of the Overview's Details: Everything (nil), Largest, Old or Duplicates. Details opens with it.
    public func openLens(_ l: FilesModel.Lens?) {
        prepareLens(l)
        let f = files
        f.menuTask = Task { await f.open(l) }
    }

    /// `openLens`, returning once the view's read and comparison are done. For the renders, tests and Dev jumps.
    public func openLensAndWait(_ l: FilesModel.Lens?) async {
        prepareLens(l)
        await files.open(l)
    }

    private func prepareLens(_ l: FilesModel.Lens?) {
        if l != nil { overview.detail = true }
        map.zoomHome()
        files.map.zoomHome()
        files.select(l)
    }

    /// A press on a tab's row in the sidebar (the owner, 2026-12-05: "when i press on the tab it should take me back
    /// to the top layer"). The tab shown is pressed again: it goes back to its top layer. Another tab: it opens at its
    /// top layer. Ticks are kept; a running clean or freeing is never touched (`topLayer`).
    public func select(_ t: Tab) {
        // From Settings a press on a tab opens that tab as it was left, at its top layer, as from another tab.
        settingsOpen = false
        topLayer(t)
        tab = t
        // The reminder's ready state is for the Junk page it opened; another tab ends it. Showing a tab reads nothing:
        // a tab not read yet shows its state before a scan, with Scan (the owner, 2026-12-07).
        if t != .junk { junk.readyFromReminder = false }
    }

    /// Settings, from its row in the sidebar, Command-comma or the app menu's "Settings…". Opening it changes nothing
    /// in the tab under it.
    public func openSettings() { settingsOpen = true }

    /// Leaves Settings for the tab that was shown before.
    public func closeSettings() { settingsOpen = false }

    /// A link brought the app forward (`AppLink`): a tab, Settings, or Junk ready to clean. It only chooses what is
    /// shown. It never cleans, frees, puts back or ticks anything; for Junk ready it unticks the person's own data
    /// (browser history), so the press it prepares takes only what rebuilds by itself. A running clean is untouched.
    /// Every link first closes what the person left open where Return acts, on every tab (`closeConfirms`): a link any
    /// web page can open never leaves the window one key press away from a clean. The tab a link shows opens at its
    /// top layer, as a press on its row does (`select`).
    public func arrive(_ target: LinkTarget) {
        closeConfirms()
        switch target {
        case .place(.tab(let t)): select(t)
        case .place(.settings): openSettings()
        case .junkReady:
            guard !junk.isWorking else { closeSettings(); tab = .junk; return }
            select(.junk)
            junk.untickOwnData()
            junk.readyFromReminder = true
        case .files:
            // What the Files tab was before 2026-12-07: the old files when there are some, else the largest.
            select(.overview)
            guard junk.step == .none, files.step == .none else { return }
            openLens(files.index == nil || files.oldBytes > 0 ? .old : .largest)
        }
    }

    /// "Never Touch This" from a row's menu: the path joins the keep list in Settings, and every tab follows at once
    /// (SPEC section 3, rule 11).
    public func neverTouch(_ path: String) { settings.lists.addKeep(path) }

    /// Closes every state on every tab whose filled button takes Return and acts: the exact list before a clean
    /// (Junk's, shown on Junk or the Overview; that of the person's own files and their duplicates; Apps'), and the
    /// page of an item that runs in
    /// the background (its button turns it off at once). Nothing else of a tab changes, and a running clean or
    /// freeing is never touched.
    func closeConfirms() {
        func review(_ s: JunkModel.Step) -> Bool { if case .confirming = s { return true }; return false }
        if review(junk.step) { junk.cancel() }
        if review(files.step) { files.cancel() }
        if review(apps.step) { apps.cancel() }
        if !apps.backgroundActing { apps.backgroundItemOpen = nil }
    }

    /// Puts a tab back at its top layer: the whole Map, no Details, no System Data, no rule, review, duplicates,
    /// offer, app page or leftovers. A clean's result stays until it is answered, ticks stay as they are, and while a
    /// clean or a freeing runs nothing changes.
    func topLayer(_ t: Tab) {
        func running(_ s: JunkModel.Step) -> Bool { s == .cleaning || s == .freeing }
        func review(_ s: JunkModel.Step) -> Bool { if case .confirming = s { return true }; return false }
        switch t {
        case .overview:
            guard !running(junk.step) else { return }
            if review(junk.step) { junk.cancel() }
            systemData.close()
            // A running task goes on; its row shows how it ended when Tune up opens again.
            tuneUp.close()
            guard !running(files.step) else { return }
            if review(files.step) { files.cancel() }
            files.closeOffer()
            closeLens()
            overview.detail = false
            map.zoomHome()
        case .junk:
            guard !running(junk.step) else { return }
            if review(junk.step) { junk.cancel() }
            junk.openRule = nil
            junk.detail = false
        case .apps:
            guard !running(apps.step) else { return }
            if review(apps.step) { apps.cancel() }
            apps.closePage()
            apps.leftoversOpen = false
            apps.detail = false
        }
    }

    /// Back to Everything: a view's list and lit Map close; what it read stays for the next time it opens.
    public func closeLens() {
        guard files.lens != nil else { return }
        files.select(nil)
        files.map.zoomHome()
    }

    /// The Map's block of the space no scan could name has nothing inside to zoom into. Named "Needs Full Disk
    /// Access" (hatched), it opens the access choice, as the access line's "See more" does; named "Only macOS can
    /// read", it opens System Data. System Data's "Open Junk" and "Open Apps" change the tab.
    private func wireSystemData() {
        let sd = systemData
        map.onPick = { [weak self] id in
            guard id == MapAdapter.remainderID else { return false }
            if let self, self.overview.overview?.remainderNeedsFullDiskAccess == true {
                self.access.reopen()
            } else {
                sd.open()
            }
            return true
        }
        sd.onTab = { [weak self] t in self?.tab = t }
    }

    /// What the Map is built from. When it changes, the Map is built again and the free space read again.
    struct MapInputs: Hashable {
        var revision: Int
        var scannedAt: Date?
        var ticked: Set<String>
        var junkReady: Bool
        var held: [String]
        var freed: Int
        /// The rules read so far while Junk reads: a rule read again that now finds nothing takes its orange away.
        var junkRead = -1
    }

    var mapInputs: MapInputs {
        MapInputs(revision: overview.revision, scannedAt: overview.scannedAt, ticked: junk.ticked, junkReady: junk.phase == .ready,
                  held: junk.held.map { $0.folder + "/\($0.entries.count)" }, freed: junk.freedThisSession.count,
                  junkRead: junk.running?.read.count ?? -1)
    }

    /// Builds the Map from what the Overview and Junk know now.
    public func refreshMap() async {
        // The Overview's scan notes a read that joins it while another page shows (`overviewScan`).
        _ = overviewScan
        await map.rebuild(overview: overview, junk: junk)
        await map.readFree()
    }

    /// Before the window: starts reading the saved Map, unless the first-launch choice comes first. Without
    /// "Scan when oort clean opens" it reads only what the last scan saved, nothing of the disk.
    public func begin() {
        if access.screen == .none { overview.begin(savedOnly: !scansAtOpen) }
    }

    /// At launch: the first-launch choice when there is one, then free what the receipts say is past its 7 days.
    /// By default nothing is read (the owner, 2026-12-07): the result of the last scan shows with its age, or the
    /// state before a scan, until the person presses Scan (`scan()`). With Settings' "Scan when oort clean opens" on,
    /// the disk is read as before that day.
    public func start() async {
        // The free space is a fact of the file system, read at once, so the headline has its figure from the first
        // moment and nothing moves when it arrives.
        await map.readFree()
        await access.waitUntilChosen()
        await access.refresh()
        // The apps of the last read, at once with their age; with "Scan when oort clean opens" on, the Apps tab reads
        // them again behind it when it is shown.
        apps.showSaved()
        guard scansAtOpen else {
            junk.showSaved()
            async let b: Void = overview.start(savedOnly: true)
            async let a: Void = junk.freeExpired()
            _ = await (a, b)
            return
        }
        scanAsked = true
        // The Overview first and at once: the saved Map does not wait for expired cleans or Junk's rules.
        async let b: Void = overview.start()
        async let a: Void = { await self.junk.freeExpired(); await self.junk.scan() }()
        async let c: Void = { if await self.access.askRemaining() { await self.readAgain() } }()
        _ = await (a, b, c)
    }

    /// True while the Overview, Junk or Apps read the disk.
    public var isScanning: Bool { overview.isScanning || junk.phase == .scanning || apps.phase == .scanning }

    /// The Overview's scan, for its progress indicator (docs/DESIGN.md section 4, "A scan"): the walk of the disk and
    /// Junk's rules, the two reads the page draws, and Apps' read as a share of the same scan when it runs beside
    /// them. Apps read alone is Apps' own, not the Overview's.
    public var overviewScan: ScanReading {
        var running: [ScanMeter.Part: Double] = [:]
        if let f = overview.walkFraction { running[.walk] = f }
        if let f = junk.readFraction { running[.rules] = f }
        if let f = apps.readFraction, !running.isEmpty || !scanMeter.joined.isEmpty { running[.apps] = f }
        if let f = scanMeter.take(running) { return .reading(f) }
        if case .failed = overview.phase { return .failed }
        return .done
    }
    /// Which reads the Overview's scan running now is made of. Kept from one look to the next; not observed.
    @ObservationIgnored var scanMeter = ScanMeter()

    /// The person's Scan, from the state before a scan or from an earlier run's result on any tab: one scan feeds the
    /// Overview, Junk and Apps, as one press. The Overview brings its saved scan up to date when it can (as a launch did
    /// before 2026-12-07); its changes are then followed while the app runs. With the folder-by-folder choice,
    /// macOS's questions for Desktop, Documents and Downloads come now, one after another, while the Map draws what
    /// it can; an allowed folder is read when they are done. Returns when Junk and Apps are read; the Overview goes on.
    public func scan() async {
        guard !isScanning else { return }
        scanAsked = true
        apps.readsWhenShown = true
        let overview = overview
        Task { await overview.start() }
        async let a: Void = junk.scan()
        async let b: Void = apps.scan()
        async let c: Void = { if await self.access.askRemaining() { await self.readAgain() } }()
        _ = await (a, b, c)
    }

    /// The Overview's "Scan again" and Command-R there: the Overview walks the whole disk afresh, and Junk and Apps
    /// read again, as one scan.
    public func scanAgain() async {
        guard !isScanning else { return }
        scanAsked = true
        apps.readsWhenShown = true
        let overview = overview
        Task { await overview.scan() }
        async let a: Void = junk.scan()
        async let b: Void = apps.scan()
        _ = await (a, b)
    }

    /// The keep or skip list changed in Settings (SPEC section 3, rule 11). The lists of the person's own files hide
    /// what is kept at once; a new
    /// skip folder is no longer read by the Overview's live session, which starts again with the new list; Junk reads
    /// again when it shows its list. The Apps tab follows at its next read; its engine refuses kept items anyway.
    public func personalListsChanged(skipChanged: Bool) async {
        // Only a read the person asked for in this run is read again; a result from an earlier run stays as it is
        // until they press Scan, and a Clean reads the rules again anyway (`JunkModel.clean`).
        if skipChanged && scanAsked {
            let overview = overview
            Task { await overview.start(forceFullScan: true) }
        }
        await files.listsChanged()
        if scanAsked && junk.phase == .ready && junk.step == .none && junk.savedAt == nil { await junk.scan() }
        // An earlier run's read leaves out what the lists keep now, without a read.
        if junk.savedAt != nil { junk.showSaved(again: true) }
    }

    /// The app may see more than before, or Settings' "Scan again" was pressed: the Map and Junk read again.
    public func readAgain() async {
        scanAsked = true
        let overview = overview
        Task { await overview.start(forceFullScan: true) }
        // A Junk read still running started before the change; the next one reads with the new access.
        while junk.phase == .scanning { try? await Task.sleep(for: .milliseconds(100)) }
        await junk.scan()
    }
}

/// The window's content: the floating sidebar and the page.
public struct RootView: View {
    @Bindable var model: AppModel
    @Environment(\.live) private var live
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(model: AppModel) { self.model = model }

    public var body: some View {
        HStack(spacing: 0) {
            Sidebar(model: model)
                .frame(width: Size.pane)
                .padding(Space.xs)
            // A clean's steps are states of the page itself; nothing is put on top of it.
            TabPages(place: model.place) { p in page(p) }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .clipped()
        }
        .background(Palette.windowGround)
        // Escape goes back one layer in the shown tab, whatever has the focus: a review to its stage, a rule or
        // System Data to the pile or the Map, a zoomed Map up a level, an app's page to the grid, Details to the
        // simple page (AppCommands.swift; View > Back, Command-[, does the same).
        .background {
            Button("Back") { withAnimation(Motion.reveal(reduceMotion: reduceMotion)) { model.back() } }
                .keyboardShortcut(.escape, modifiers: [])
                .disabled(model.backTarget == nil)
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
        .foregroundStyle(Palette.text)
        // The pane floats from the window's top edge, with the traffic lights inside it.
        .ignoresSafeArea()
        // No system focus ring: the controls that take the keyboard's focus draw their own, with continuous corners
        // (DESIGN.md section 9).
        .focusEffectDisabled()
        // "Never Touch This" in every row's menu that has a path: the path joins Settings' keep list.
        .environment(\.neverTouch, { [model] p in model.neverTouch(p) })
        .task(id: model.mapInputs) { await model.refreshMap() }
        // The age of an earlier run's result, said in words, follows the clock. Nothing is read.
        .task {
            guard live else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                model.minute &+= 1
            }
        }
    }

    @ViewBuilder private func page(_ place: Place) -> some View {
        switch place {
        case .settings: SettingsPlace(app: model)
        case .tab(let tab): tabPage(tab)
        }
    }

    @ViewBuilder private func tabPage(_ tab: Tab) -> some View {
        switch tab {
        case .overview: OverviewView(app: model)
        case .junk:
            JunkView(model: model.junk, capacity: CanGo.capacity(model), free: CanGo.free(model), bands: DiskBand.from(model.map.tree),
                     age: CanGo.age(model, of: model.junk.savedAt), scan: { [model] in Task { await model.scan() } })
        case .apps:
            AppsView(model: model.apps, capacity: CanGo.capacity(model), bands: DiskBand.from(model.map.tree),
                     age: CanGo.age(model, of: model.apps.savedAt), scan: { [model] in Task { await model.scan() } })
        }
    }
}

/// The system's sidebar material behind the window.
struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .sidebar
        v.blendingMode = .behindWindow
        v.state = .followsWindowActiveState
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct NotBuiltView: View {
    var title: String
    var sentence: String

    var body: some View {
        Page(title: title) { EmptyView() } content: {
            Box {
                Text(sentence).font(TypeStyle.body).foregroundStyle(Palette.text)
                    .frame(minHeight: Size.textRow)
            }
        }
    }
}
