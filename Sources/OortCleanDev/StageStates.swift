// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Every tab and every step of a clean, as states of a dummy Mac: the window test walks them at several sizes
// (WindowSizeTests.swift) and oortclean-shots draws them (--window-pass). Nothing real is read or moved.

import Foundation
import OortCleanCore
import OortCleanUI

/// One state of the app, made from a fresh dummy Mac.
public struct StageState: Sendable, CustomStringConvertible {
    public var name: String
    public var kind: DummyScenario.Kind = .typical256
    /// Whether the disk has been read, as after launch. False: the first moments of a first launch, before any read.
    public var read = true
    /// A change to the dummy Mac before it is read, for a state the scenario alone does not show.
    public var edit: (@Sendable (inout DummyScenario) -> Void)? = nil
    /// How long the dummy's reads take: none, or as measured, for a state caught while a scan runs.
    public var timing: DummyTiming = .instant
    public var setup: @MainActor @Sendable (AppModel) async -> Void
    /// Settings drawn scrolled to this section (`settingsScrolledTo`), for a state whose rows sit lower down.
    public var settingsScrolledTo: SettingsSection? = nil
    public var description: String { name }

    public init(name: String, kind: DummyScenario.Kind = .typical256, read: Bool = true, timing: DummyTiming = .instant,
                edit: (@Sendable (inout DummyScenario) -> Void)? = nil,
                setup: @escaping @MainActor @Sendable (AppModel) async -> Void) {
        self.name = name; self.kind = kind; self.read = read; self.timing = timing; self.edit = edit; self.setup = setup
    }

    /// A fresh dummy Mac in this state, with its Overview and Map read as the app has them after launch.
    @MainActor public func model() async -> AppModel {
        var scenario = DummyScenario.make(kind)
        edit?(&scenario)
        let d = DummyDisk(scenario, clock: DummyClock(timing))
        let s = d.services()
        let m: AppModel
        if !read {
            m = AppModel(services: s)
            await setup(m)
            return m
        }
        if let (o, f) = try? s.overviewWithFolders?() ?? (try s.overview(), nil) {
            m = AppModel(overview: OverviewModel(services: s, overview: o, folders: f), junk: JunkModel(services: s))
        } else {
            m = AppModel(services: s)
        }
        await m.refreshMap()
        await setup(m)
        await m.refreshMap()
        return m
    }

    /// A launch as the app makes it: nothing read, the last scan's result if one was saved (the owner, 2026-12-07).
    @MainActor static func launched(_ m: AppModel) async {
        await m.start()
        await m.refreshMap()
    }

    /// A launch, then the person's Scan, caught `seconds` in while it runs (with measured timing).
    @MainActor static func scanning(_ m: AppModel, after seconds: Double) async {
        await launched(m)
        Task { await m.scan() }
        try? await Task.sleep(for: .seconds(seconds))
        await m.refreshMap()
    }

    @MainActor static func junkReady(_ m: AppModel) async {
        await m.junk.scan()
        m.junk.tickedCommands = []
    }

    /// The Overview's Details at a view, its read and comparison done.
    @MainActor static func lens(_ m: AppModel, _ l: FilesModel.Lens) async {
        await junkReady(m)
        await m.refreshMap()
        await m.openLensAndWait(l)
    }

    /// One removed app's leftovers, 244 KB in all: its two folders keep that much, the rest of their bytes stay on the
    /// disk as smaller items of the folder above, so the disk adds up as before.
    static let smallLeftovers: @Sendable (inout DummyScenario) -> Void = { s in
        s.leftovers = Array(s.leftovers.prefix(1))
        let parts = s.leftovers.flatMap { $0.parts.map(\.path) }
        for i in s.leaves.indices {
            guard let part = parts.first(where: { s.leaves[i].path.hasPrefix($0 + "/") }) else { continue }
            let keep: Int64 = 122_000
            let rest = s.leaves[i].bytes - keep
            s.leaves[i].bytes = keep
            if rest > 0 {
                let above = (part as NSString).deletingLastPathComponent
                s.leaves.append(DummyLeaf(path: above + "/(smaller items)", bytes: rest, role: .filler))
            }
        }
    }

    /// The first folder of the Overview's Map whose context menu may remove it: a folder inside one of the person's
    /// folders. Its id and path.
    @MainActor public static func removableBlock(_ m: AppModel) -> (MapID, String)? {
        guard let t = m.map.tree else { return nil }
        var found: (MapID, String)?
        func walk(_ n: MapNode) {
            guard found == nil else { return }
            if let p = m.overviewPath(n), m.overviewRemoveRefusal(p, kind: n.kind) == nil { found = (n.id, p); return }
            n.children.forEach(walk)
        }
        walk(t)
        return found
    }

    public static let all: [StageState] = [
        // The first open (SPEC section 8): the card over the Overview before any scan, with the free space read.
        StageState(name: "access choice", kind: .accessChoice, read: false, edit: { $0.savedMap = false }) { m in await m.map.readFree() },
        StageState(name: "access waiting", kind: .accessChoice, read: false, edit: { $0.savedMap = false }) { m in
            await m.map.readFree(); m.access.chooseFull()
        },
        // Full access has not appeared after a while: the card offers "Open again".
        StageState(name: "access open again", kind: .accessAllRefused, read: false, edit: { $0.savedMap = false }) { m in
            await m.map.readFree()
            m.access.pollSeconds = 0.05; m.access.hintSeconds = 0.05
            m.access.chooseFull()
            for _ in 0..<200 where !m.access.relaunchHint { try? await Task.sleep(for: .milliseconds(10)) }
        },
        // The card opened again from the Map's line, after Documents was refused: "Not now" closes it.
        StageState(name: "access again", kind: .accessOneRefused) { m in
            m.access.chooseFolders(); _ = await m.access.askRemaining(); await m.junk.scan(); await m.refreshMap()
            m.access.reopen()
        },
        // What a launch shows since 2026-12-07: nothing is read until the person presses Scan.
        StageState(name: "overview before a scan", read: false, edit: { $0.savedMap = false }) { m in await launched(m) },
        // Without Full Disk Access the first launch asks first; the person chose folder by folder.
        StageState(name: "overview before a scan without full access", kind: .partlyHidden, read: false,
                    edit: { $0.savedMap = false }) { m in m.access.chooseFolders(); await launched(m) },
        StageState(name: "overview old result", read: false) { m in await launched(m) },
        StageState(name: "overview old result updating", read: false, timing: .realistic) { m in await scanning(m, after: 0.5) },
        StageState(name: "overview scanning", read: false, timing: .realistic, edit: { $0.savedMap = false }) { m in
            await scanning(m, after: 0.6)
        },
        StageState(name: "overview reading", kind: .firstLaunch, read: false) { m in await m.map.readFree() },
        StageState(name: "overview") { m in await m.junk.scan(); await m.refreshMap() },
        StageState(name: "overview details") { m in await m.junk.scan(); await m.refreshMap(); m.overview.detail = true },
        StageState(name: "overview nothing left", kind: .nothingLeft) { m in await m.junk.scan(); await m.refreshMap() },
        StageState(name: "overview nothing ticked") { m in await junkReady(m); m.junk.ticked = []; await m.refreshMap() },
        StageState(name: "overview without full access", kind: .partlyHidden) { m in
            m.access.chooseFolders(); await m.junk.scan(); await m.refreshMap()
        },
        StageState(name: "system data") { m in await m.refreshMap(); m.systemData.open() },
        StageState(name: "tune up") { m in await m.refreshMap(); m.overview.detail = true; m.tuneUp.open() },
        StageState(name: "tune up after runs") { m in
            await m.refreshMap(); m.overview.detail = true; m.tuneUp.open()
            m.tuneUp.show(.restartFinder, .done("The Finder started again."))
            m.tuneUp.show(.emptyDiskCache, .failed(TuneUpRunner.notFinished(.emptyDiskCache)))
            m.tuneUp.show(.verifyDisk, .running)
        },
        StageState(name: "overview review") { m in await junkReady(m); m.junk.askToClean() },
        StageState(name: "overview after a clean") { m in await junkReady(m); m.junk.askToClean(); await m.junk.confirmClean() },
        StageState(name: "overview zoomed after a clean") { m in
            await junkReady(m); m.junk.askToClean(); await m.junk.confirmClean()
            if let inner = m.map.tree?.children.first(where: { !$0.children.isEmpty }) { m.map.zoom(to: inner.id) }
        },
        // After a clean's Done: Junk reads again and nothing is ticked, the calm state of the Overview and of the pile.
        StageState(name: "overview after done") { m in
            await junkReady(m); m.junk.askToClean(); await m.junk.confirmClean(); await m.junk.freeNowAfterClean(); await m.junk.done()
        },
        StageState(name: "junk before a scan", read: false, edit: { $0.savedMap = false }) { m in await launched(m); m.tab = .junk },
        StageState(name: "junk old result", read: false) { m in await launched(m); m.tab = .junk },
        StageState(name: "junk reading", timing: .realistic) { m in m.tab = .junk; Task { await m.junk.scan() }; try? await Task.sleep(for: .seconds(0.3)) },
        StageState(name: "junk nothing left", kind: .nothingLeft) { m in m.tab = .junk; await m.junk.scan() },
        StageState(name: "junk pile") { m in m.tab = .junk; await junkReady(m) },
        StageState(name: "junk review list") { m in m.tab = .junk; await junkReady(m); m.junk.detail = true },
        StageState(name: "junk rule") { m in
            m.tab = .junk; await junkReady(m); m.junk.openRule = m.junk.report?.groups.first { !$0.items.isEmpty }?.ruleId
        },
        StageState(name: "junk clean review") { m in m.tab = .junk; await junkReady(m); m.junk.askToClean() },
        StageState(name: "junk clean review with a tool", kind: .developer) { m in
            m.tab = .junk; await m.junk.scan(); m.junk.askToClean()
        },
        StageState(name: "junk review of a tool alone", kind: .developer) { m in
            m.tab = .junk; await m.junk.scan(); m.junk.ticked = []; m.junk.tickedCommands = ["simulators-unavailable"]; m.junk.askToClean()
        },
        StageState(name: "junk cleaning") { m in m.tab = .junk; await junkReady(m); m.junk.step = .cleaning },
        StageState(name: "junk moved") { m in m.tab = .junk; await junkReady(m); m.junk.askToClean(); await m.junk.confirmClean() },
        StageState(name: "junk freeing") { m in m.tab = .junk; await junkReady(m); m.junk.step = .freeing },
        StageState(name: "junk freed") { m in
            m.tab = .junk; await junkReady(m); m.junk.askToClean(); await m.junk.confirmClean(); await m.junk.freeNowAfterClean()
        },
        StageState(name: "junk after done") { m in
            m.tab = .junk; await junkReady(m); m.junk.askToClean(); await m.junk.confirmClean(); await m.junk.freeNowAfterClean()
            await m.junk.done()
        },
        // Tools' own cleanups (2026-12-09): only tools ticked on a first read; a first run of tools alone; the page
        // after a clean with its tools and Done; and the tools run again with nothing new in their folders.
        StageState(name: "junk tools due") { m in
            m.tab = .junk; await m.junk.scan(); m.junk.ticked = []
        },
        // Two tools ticked and nothing else: the headline counts them ("2 tool cleanups", the owner, 2026-12-09).
        StageState(name: "junk tools due two", kind: .developer) { m in
            m.tab = .junk; await m.junk.scan(); m.junk.ticked = []
            let two = (m.junk.report?.groups ?? []).filter { $0.command?.blockers.isEmpty == true }.prefix(2).map(\.ruleId)
            m.junk.tickedCommands = Set(two)
        },
        StageState(name: "junk tools freed") { m in
            m.tab = .junk; await m.junk.scan(); m.junk.ticked = []; m.junk.askToClean(); await m.junk.confirmClean()
        },
        StageState(name: "junk after clean with tools") { m in
            m.tab = .junk; await m.junk.scan(); m.junk.askToClean(); await m.junk.confirmClean(); await m.junk.done()
        },
        StageState(name: "junk tools again freed") { m in
            m.tab = .junk; await m.junk.scan(); m.junk.askToClean(); await m.junk.confirmClean(); await m.junk.done()
            // The tools ticked again, as the read after Done ticked them before 2026-12-09, or as a person ticks them.
            m.junk.ticked = []
            for g in m.junk.report?.groups ?? [] where g.command?.ticked == true { m.junk.tickedCommands.insert(g.ruleId) }
            m.junk.askToClean(); await m.junk.confirmClean()
        },
        // The views of the Overview's Details (2026-12-07, the Files tab merged into the Overview): each lights its
        // files on the one Map and lists them beside it.
        StageState(name: "overview largest") { m in await lens(m, .largest) },
        StageState(name: "overview largest reading") { m in await junkReady(m); m.openLens(.largest) },
        StageState(name: "overview largest nothing", kind: .nothingLeft) { m in await lens(m, .largest) },
        // Long file names: a list row keeps one line and its size.
        StageState(name: "overview largest long names", kind: .ownFiles) { m in await lens(m, .largest) },
        StageState(name: "overview old") { m in await lens(m, .old) },
        StageState(name: "overview old reading") { m in await junkReady(m); m.openLens(.old) },
        StageState(name: "overview old nothing", kind: .nothingLeft) { m in await lens(m, .old) },
        StageState(name: "overview old selection") { m in
            await lens(m, .old); m.files.selection = Set(m.files.rows.prefix(2))
        },
        // Folder by folder with Documents refused: Documents is named as not looked at, with the way back to the choice.
        StageState(name: "overview largest without full access", kind: .accessOneRefused) { m in
            m.access.chooseFolders(); _ = await m.access.askRemaining(); await lens(m, .largest)
        },
        StageState(name: "overview largest selection") { m in
            await lens(m, .largest); m.files.selection = Set(m.files.rows.prefix(3))
        },
        StageState(name: "overview largest review") { m in
            await lens(m, .largest); m.files.selection = Set(m.files.rows.prefix(3)); m.files.askToRemove()
        },
        StageState(name: "overview largest freed") { m in
            await lens(m, .largest); m.files.selection = Set(m.files.rows.prefix(3)); m.files.askToRemove()
            await m.files.confirmClean(); await m.files.freeNowAfterClean()
        },
        // Recently removed: a removal of the person's own files held for 7 days, at the end of Everything.
        StageState(name: "overview details recently removed") { m in
            m.keepsRemoved = true
            await lens(m, .largest); m.files.selection = Set(m.files.rows.prefix(2)); m.files.askToRemove()
            await m.files.confirmClean(); await m.files.done()
            m.closeLens(); m.overview.detail = true
            await m.files.loadHeld()
        },
        StageState(name: "overview duplicates") { m in await lens(m, .duplicates) },
        StageState(name: "overview duplicates reading") { m in await junkReady(m); m.openLens(.duplicates) },
        StageState(name: "overview duplicates nothing", kind: .nothingLeft) { m in await lens(m, .duplicates) },
        StageState(name: "overview duplicates ticked") { m in
            await lens(m, .duplicates)
            if let g = m.files.dupes?.report?.groups.first, let d = m.files.dupes, let c = g.copies.first(where: { $0.path != d.keeps(g) }) {
                m.files.toggleDuplicate(c.path)
            }
        },
        StageState(name: "overview duplicates review") { m in
            await lens(m, .duplicates)
            if let g = m.files.dupes?.report?.groups.first, let d = m.files.dupes, let c = g.copies.first(where: { $0.path != d.keeps(g) }) {
                m.files.toggleDuplicate(c.path)
            }
            m.files.askToRemoveDuplicates()
        },
        StageState(name: "overview duplicates freed") { m in
            await lens(m, .duplicates)
            if let g = m.files.dupes?.report?.groups.first, let d = m.files.dupes, let c = g.copies.first(where: { $0.path != d.keeps(g) }) {
                m.files.toggleDuplicate(c.path)
            }
            m.files.askToRemoveDuplicates(); await m.files.confirmClean()
        },
        // A block's "Remove" on the Overview's Map (its context menu): the exact list in place.
        StageState(name: "overview block remove") { m in
            await junkReady(m)
            if let (id, path) = removableBlock(m) { await m.files.askToRemove(diskFolder: path, id: id) }
        },
        StageState(name: "overview block remove freed") { m in
            await junkReady(m)
            if let (id, path) = removableBlock(m) { await m.files.askToRemove(diskFolder: path, id: id); await m.files.confirmClean() }
        },
        // The offer of oort (SPEC section 7) from each of its entries: beside Old's and Largest's lists, for a
        // selection, for one small file, and from the Overview's line on a Mac full of its own files.
        StageState(name: "offer") { m in
            await lens(m, .old); if let o = m.files.offerSubject { m.files.showOffer(o) }
        },
        StageState(name: "offer details largest") { m in
            await lens(m, .largest); if let o = m.files.offerSubject { m.files.showOffer(o) }
        },
        StageState(name: "offer selection") { m in
            await lens(m, .largest); m.files.selection = Set(m.files.rows.prefix(3))
            if let o = m.files.selectionOffer { m.files.showOffer(o) }
        },
        StageState(name: "offer small") { m in
            await lens(m, .largest)
            if let idx = m.files.index, let f = m.files.rows.min(by: { idx.files[Int($0)].allocated < idx.files[Int($1)].allocated }) {
                m.files.selection = [f]
            }
            if let o = m.files.selectionOffer { m.files.showOffer(o) }
        },
        StageState(name: "offer from the overview", kind: .ownFiles) { m in
            await m.junk.scan(); await m.refreshMap()
            if let b = m.ownFilesOffer { m.files.showOffer(b) }
        },
        // A long figure: every own file of a 2 TB Mac, as the Overview's line would offer it on a fuller disk.
        StageState(name: "offer large", kind: .big2TB) { m in
            await m.junk.scan(); await m.refreshMap()
            if let t = m.map.tree { m.files.showOffer(t.children.reduce(0) { $0 + $1.bytes(of: .yourFiles) }) }
        },
        StageState(name: "apps before a scan", read: false, edit: { $0.savedMap = false }) { m in await launched(m); m.tab = .apps },
        StageState(name: "apps old result", read: false) { m in await launched(m); m.tab = .apps },
        StageState(name: "apps") { m in m.tab = .apps; await m.apps.appear() },
        StageState(name: "apps details") { m in m.tab = .apps; await m.apps.appear(); m.apps.detail = true },
        // The pointer on the largest app: the detail line with the app's own icon (docs/DESIGN.md section 1, 2026-12-09).
        StageState(name: "apps hovered") { m in m.tab = .apps; await m.apps.appear(); m.apps.hovered = m.apps.apps.first?.bundle.path },
        // Removed apps left under 1 MB: "Review leftovers" is quiet, so the row's trailing end has no filled action.
        StageState(name: "apps small leftovers", edit: smallLeftovers) { m in m.tab = .apps; await m.apps.appear() },
        StageState(name: "apps small leftovers details", edit: smallLeftovers) { m in
            m.tab = .apps; await m.apps.appear(); m.apps.detail = true
        },
        StageState(name: "app page") { m in
            m.tab = .apps; await m.apps.appear(); if let a = m.apps.apps.first { await m.apps.openPage(a) }
        },
        // An app nothing of which can go: the caution line under its bar, with its mark.
        StageState(name: "app page made by Apple", edit: { s in
            for i in s.apps.indices { s.apps[i].notRemovable = "Made by Apple. oort clean leaves Apple's apps alone." }
        }) { m in
            m.tab = .apps; await m.apps.appear(); if let a = m.apps.apps.first { await m.apps.openPage(a) }
        },
        StageState(name: "app review") { m in
            m.tab = .apps; await m.apps.appear(); if let a = m.apps.apps.first { await m.apps.openPage(a); m.apps.askToRemoveApp() }
        },
        StageState(name: "app moved") { m in
            m.tab = .apps; await m.apps.appear()
            if let a = m.apps.apps.first { await m.apps.openPage(a); m.apps.askToRemoveApp(); await m.apps.confirmClean() }
        },
        StageState(name: "leftovers") { m in m.tab = .apps; await m.apps.appear(); m.apps.leftoversOpen = true },
        // Settings, a place in the sidebar: the stage's header and a list that scrolls, no button row.
        StageState(name: "settings") { m in await m.junk.scan(); m.openSettings() },
        // About with the released app's updater rows (a sample: the Dev build has no updater), scrolled to them.
        {
            var s = StageState(name: "settings about, updater") { m in
                await m.junk.scan(); m.openSettings()
                m.settings.updates = Updates(automatic: true, lastChecked: Date(timeIntervalSince1970: 1_796_830_000))
                m.settings.updates?.refresh(automatic: true, canCheck: true, lastChecked: Date(timeIntervalSince1970: 1_796_830_000))
            }
            s.settingsScrolledTo = .about
            return s
        }(),
    ]
}


public enum StageStates {
    public typealias State = StageState
    public static var all: [StageState] { StageState.all }

    /// Every list with ticks (docs/DESIGN.md, "Interaction rules"): the interaction tests and `--rows-only` use them.
    public static let tickLists: [StageState] = [
        StageState(name: "junk rule") { m in
            m.tab = .junk; await StageState.junkReady(m); m.junk.openRule = m.junk.report?.groups.first { !$0.items.isEmpty }?.ruleId
        },
        StageState(name: "junk review list, a rule open") { m in
            m.tab = .junk; await StageState.junkReady(m); m.junk.detail = true
            if let g = m.junk.report?.groups.first(where: { !$0.items.isEmpty }) { m.junk.expanded = [g.ruleId] }
        },
        StageState(name: "junk review list, a tool", kind: .developer) { m in
            m.tab = .junk; await m.junk.scan(); m.junk.detail = true
            m.junk.expanded = Set(m.junk.report?.groups.filter { $0.command != nil }.map(\.ruleId) ?? [])
        },
        StageState(name: "app page") { m in
            m.tab = .apps; await m.apps.appear(); if let a = m.apps.apps.first { await m.apps.openPage(a) }
        },
        // A removed app's parts are tick rows once its row is open.
        StageState(name: "leftovers") { m in
            m.tab = .apps; await m.apps.appear(); m.apps.leftoversOpen = true
            if m.apps.leftovers.count > 1, let l = m.apps.leftovers.first { m.apps.leftoversExpanded = [l.id] }
        },
        StageState(name: "overview duplicates") { m in await StageState.lens(m, .duplicates) },
        StageState(name: "overview largest") { m in await StageState.lens(m, .largest) },
        StageState(name: "settings") { m in await m.junk.scan(); m.openSettings() },
    ]
}
