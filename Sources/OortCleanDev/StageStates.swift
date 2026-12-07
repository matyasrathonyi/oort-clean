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
    public var setup: @MainActor @Sendable (AppModel) async -> Void
    public var description: String { name }

    public init(name: String, kind: DummyScenario.Kind = .typical256, read: Bool = true,
                edit: (@Sendable (inout DummyScenario) -> Void)? = nil,
                setup: @escaping @MainActor @Sendable (AppModel) async -> Void) {
        self.name = name; self.kind = kind; self.read = read; self.edit = edit; self.setup = setup
    }

    /// A fresh dummy Mac in this state, with its Overview and Map read as the app has them after launch.
    @MainActor public func model() async -> AppModel {
        var scenario = DummyScenario.make(kind)
        edit?(&scenario)
        let d = DummyDisk(scenario, clock: DummyClock(.instant))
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

    @MainActor static func junkReady(_ m: AppModel) async {
        await m.junk.scan()
        m.junk.tickedCommands = []
    }

    public static let all: [StageState] = [
        StageState(name: "access choice", kind: .accessChoice) { _ in },
        StageState(name: "access waiting", kind: .accessChoice) { m in m.access.chooseFull() },
        StageState(name: "overview reading", kind: .firstLaunch, read: false) { _ in },
        StageState(name: "overview") { m in await m.junk.scan(); await m.refreshMap() },
        StageState(name: "overview details") { m in await m.junk.scan(); await m.refreshMap(); m.overview.detail = true },
        StageState(name: "system data") { m in await m.refreshMap(); m.systemData.open() },
        StageState(name: "tune up") { m in await m.refreshMap(); m.overview.detail = true; m.tuneUp.open() },
        StageState(name: "tune up after runs") { m in
            await m.refreshMap(); m.overview.detail = true; m.tuneUp.open()
            m.tuneUp.show(.restartFinder, .done("The Finder started again."))
            m.tuneUp.show(.emptyDiskCache, .failed("Unable to purge disk buffers: Operation not permitted"))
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
        StageState(name: "junk reading") { m in m.tab = .junk },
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
        StageState(name: "files chooser", kind: .firstLaunch) { m in m.tab = .files; await m.files.appear() },
        StageState(name: "files map") { m in m.tab = .files; await m.files.appear() },
        StageState(name: "files details") { m in m.tab = .files; await m.files.appear(); m.files.detail = true },
        StageState(name: "files details old") { m in m.tab = .files; await m.files.appear(); m.files.show = .old; m.files.detail = true },
        StageState(name: "files selection") { m in
            m.tab = .files; await m.files.appear(); m.files.detail = true; m.files.selection = Set(m.files.rows.prefix(3))
        },
        StageState(name: "files review") { m in
            m.tab = .files; await m.files.appear(); m.files.selection = Set(m.files.rows.prefix(3)); m.files.askToRemove()
        },
        StageState(name: "files freed") { m in
            m.tab = .files; await m.files.appear(); m.files.selection = Set(m.files.rows.prefix(3)); m.files.askToRemove()
            await m.files.confirmClean(); await m.files.freeNowAfterClean()
        },
        StageState(name: "duplicates") { m in m.tab = .files; await m.files.appear(); await m.files.showDuplicates() },
        StageState(name: "duplicates ticked") { m in
            m.tab = .files; await m.files.appear(); await m.files.showDuplicates()
            if let g = m.files.dupes?.report?.groups.first, let d = m.files.dupes, let c = g.copies.first(where: { $0.path != d.keeps(g) }) {
                m.files.toggleDuplicate(c.path)
            }
        },
        // The offer of oort (SPEC section 7) from each of its entries: beside "Review", in Details with Largest, for a
        // selection, for one small file, and from the Overview's line on a Mac full of its own files.
        StageState(name: "offer") { m in
            m.tab = .files; await m.files.appear(); if let o = m.files.offerSubject { m.files.showOffer(o) }
        },
        StageState(name: "offer details largest") { m in
            m.tab = .files; await m.files.appear(); m.files.show = .largest; m.files.detail = true
            if let o = m.files.offerSubject { m.files.showOffer(o) }
        },
        StageState(name: "offer selection") { m in
            m.tab = .files; await m.files.appear(); m.files.selection = Set(m.files.rows.prefix(3))
            if let o = m.files.selectionOffer { m.files.showOffer(o) }
        },
        StageState(name: "offer small") { m in
            m.tab = .files; await m.files.appear()
            if let idx = m.files.index, let f = m.files.rows.min(by: { idx.files[Int($0)].allocated < idx.files[Int($1)].allocated }) {
                m.files.selection = [f]
            }
            if let o = m.files.selectionOffer { m.files.showOffer(o) }
        },
        StageState(name: "offer from the overview", kind: .ownFiles) { m in
            await m.junk.scan(); await m.refreshMap(); m.tab = .files
            if let b = m.ownFilesOffer { m.files.showOffer(b) }
        },
        // A long figure: every own file of a 2 TB Mac, as the Overview's line would offer it on a fuller disk.
        StageState(name: "offer large", kind: .big2TB) { m in
            await m.junk.scan(); await m.refreshMap(); m.tab = .files
            if let t = m.map.tree { m.files.showOffer(t.children.reduce(0) { $0 + $1.bytes(of: .yourFiles) }) }
        },
        StageState(name: "apps") { m in m.tab = .apps; await m.apps.appear() },
        StageState(name: "apps details") { m in m.tab = .apps; await m.apps.appear(); m.apps.detail = true },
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
        StageState(name: "duplicates") { m in m.tab = .files; await m.files.appear(); await m.files.showDuplicates() },
        StageState(name: "settings") { m in await m.junk.scan(); m.openSettings() },
    ]
}
