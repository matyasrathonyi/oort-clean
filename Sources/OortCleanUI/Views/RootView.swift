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
        access.onGained = { [weak self] in await self?.readAgain() }
        settings = SettingsModel(app: self)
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
        // The reminder's ready state is for the Junk page it opened; another tab ends it.
        if t != .junk { junk.readyFromReminder = false }
        // Junk not read yet (Settings' "Scan when the app opens" off): it reads when its tab is shown.
        if t == .junk, junk.phase == .idle { let j = junk; Task { await j.scan() } }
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

    /// The Map's hatched block opens System Data (it has nothing inside to zoom into), and System Data's "Open
    /// Junk" and "Open Apps" change the tab.
    private func wireSystemData() {
        let sd = systemData
        map.onPick = { id in
            guard id == MapAdapter.remainderID else { return false }
            sd.open()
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
    }

    var mapInputs: MapInputs {
        MapInputs(revision: overview.revision, scannedAt: overview.scannedAt, ticked: junk.ticked, junkReady: junk.phase == .ready,
                  held: junk.held.map { $0.folder + "/\($0.entries.count)" }, freed: junk.freedThisSession.count)
    }

    /// Builds the Map from what the Overview and Junk know now.
    public func refreshMap() async {
        await map.rebuild(overview: overview, junk: junk)
        await map.readFree()
    }

    /// Before the window: starts reading the saved Map, unless the first-launch choice comes first.
    public func begin() {
        if access.screen == .none { overview.begin() }
    }

    /// At launch: the first-launch choice when there is one, then free what the receipts say is past its 7 days and
    /// read the disk. With the folder-by-folder choice, macOS's questions for Desktop, Documents and Downloads come
    /// now, one after another, while the Map draws what it can; an allowed folder is read when they are done.
    public func start() async {
        await access.waitUntilChosen()
        await access.refresh()
        // The Overview first and at once: the saved Map does not wait for expired cleans or Junk's rules.
        async let b: Void = overview.start()
        // Settings' "Scan when the app opens" off: Junk reads when its tab is first shown, or on "Scan again".
        let readJunk = junk.services.prefs.get(Prefs.scanAtOpen)
        async let a: Void = { await self.junk.freeExpired(); if readJunk { await self.junk.scan() } }()
        async let c: Void = { if await self.access.askRemaining() { await self.readAgain() } }()
        _ = await (a, b, c)
    }

    /// The keep or skip list changed in Settings (SPEC section 3, rule 11). The lists of the person's own files hide
    /// what is kept at once; a new
    /// skip folder is no longer read by the Overview's live session, which starts again with the new list; Junk reads
    /// again when it shows its list. The Apps tab follows at its next read; its engine refuses kept items anyway.
    public func personalListsChanged(skipChanged: Bool) async {
        if skipChanged {
            let overview = overview
            Task { await overview.start(forceFullScan: true) }
        }
        await files.listsChanged()
        if junk.phase == .ready && junk.step == .none { await junk.scan() }
    }

    /// The app may see more than before: the Map and Junk read again.
    public func readAgain() async {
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
            JunkView(model: model.junk, capacity: model.overview.overview?.volume.totalCapacity,
                     free: model.map.free ?? model.overview.overview?.volume.available, bands: DiskBand.from(model.map.tree))
        case .apps: AppsView(model: model.apps, capacity: model.overview.overview?.volume.totalCapacity, bands: DiskBand.from(model.map.tree))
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
