// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The window's size belongs to the person (docs/DESIGN.md section 8, WindowShell.swift). Every tab and every step of
// a clean is laid out in a hosted window at several sizes: the window keeps its frame, the stage's header and its
// anchored buttons lie inside the window, and the middle's content fits the room it was given (a longer list scrolls
// inside it). The first time this ran, the Junk review grew the window to 918 pt and the Apps grid to 1714 pt.

import AppKit
import OortCleanCore
@testable import OortCleanDev
@testable import OortCleanUI
import SwiftUI
import Testing

@MainActor @Suite struct WindowKeepsItsSize {
    static let sizes: [CGSize] = [Size.windowMin, Size.window, CGSize(width: 1600, height: 1000), CGSize(width: 1400, height: 560)]

    func window(_ m: AppModel, _ size: CGSize, _ probe: StageProbe) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: true)
        w.contentMinSize = Size.windowMin
        w.contentView = WindowShell.host(AppRoot(model: m).environment(\.stageProbe, probe))
        return w
    }

    /// Lays the window out and lets the geometry reports arrive.
    func settle(_ w: NSWindow) async {
        w.contentView?.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(20))
        w.contentView?.layoutSubtreeIfNeeded()
    }

    func check(_ w: NSWindow, _ size: CGSize, _ probe: StageProbe, _ what: String, stage: Bool = true, gaps: Bool = false) {
        let bounds = w.contentView?.bounds ?? .zero
        #expect(bounds.size == size, "\(what): the window became \(bounds.size)")
        if let room = probe.frames[.picture], let content = probe.frames[.pictureContent] {
            #expect(content.height <= room.height + 1, "\(what): the middle needs \(content.height) pt and has \(room.height)")
        }
        guard stage else { return }
        let inside = bounds.insetBy(dx: -0.5, dy: -0.5)
        guard let header = probe.frames[.header] else { Issue.record("\(what): no stage was laid out"); return }
        #expect(inside.contains(header), "\(what): the header \(header) is outside \(bounds.size)")
        // Settings has no button row: its list runs to the stage's foot and stays inside the window.
        if what.hasPrefix("settings") {
            #expect(probe.frames[.buttons] == nil, "\(what): Settings drew a button row")
            if let room = probe.frames[.picture] {
                #expect(inside.contains(room), "\(what): the list \(room) leaves the window")
                #expect(header.maxY <= room.minY + 0.5, "\(what): the header runs into the list")
                #expect(abs(bounds.maxY - room.maxY - Space.l) <= 1.5, "\(what): the list ends \(bounds.maxY - room.maxY) pt above the window's foot")
            } else {
                Issue.record("\(what): no list was laid out")
            }
            return
        }
        guard let buttons = probe.frames[.buttons] else { Issue.record("\(what): no button row was laid out"); return }
        #expect(inside.contains(header), "\(what): the header \(header) is outside \(bounds.size)")
        #expect(inside.contains(buttons), "\(what): the buttons \(buttons) are outside \(bounds.size)")
        #expect(header.maxY <= buttons.minY, "\(what): the header \(header) runs into the buttons \(buttons)")
        // The picture fills the room between the headline and the buttons: its bottom edge sits the stage's one gap
        // (`Space.l`, inside the button row's frame) above the buttons, the same gap as under the headline (inside
        // the header's frame), at every size. Nothing reserves height for something that is not shown.
        // Files before a folder is chosen reads nothing, so its calm box takes the height of its words: the picture
        // starts under the headline and ends above the buttons, with the room under it left empty.
        if gaps, let content = probe.frames[.pictureContent] {
            let below = buttons.minY - content.maxY
            let above = content.minY - header.maxY
            if what.hasPrefix("files chooser") {
                #expect(abs(above) <= 1.5, "\(what): \(Int(above)) pt between the headline and the picture")
                #expect(below >= -1.5, "\(what): the picture runs \(Int(-below)) pt into the buttons")
            } else {
                #expect(abs(below) <= 1.5, "\(what): \(Int(below)) pt more between the picture and the buttons")
                #expect(abs(above - below) <= 1.5, "\(what): \(Int(above)) pt above the picture, \(Int(below)) pt below it")
            }
        }
        // The detail line, where a picture has one, is part of the picture: inside its room, at its own height, never
        // into the gap above the buttons.
        if let line = probe.frames[.detail], let room = probe.frames[.picture] {
            #expect(abs(line.height - DetailLineMetrics.height) <= 0.5, "\(what): the detail line is \(line.height) pt high")
            #expect(line.minY >= room.minY - 0.5 && line.maxY <= room.maxY + 0.5, "\(what): the detail line \(line) leaves the picture \(room)")
            // The button row's frame holds the gap above the buttons, so the line ends at or above its top.
            #expect(line.maxY <= buttons.minY + 1.5, "\(what): the detail line runs into the buttons' gap")
        }
    }

    /// A block pointed at and left again moves nothing on the stage: the detail line keeps its height and place, and
    /// so do the picture, the header and the buttons (docs/DESIGN.md section 9, "Hover").
    @Test(arguments: ["overview", "overview details", "junk pile", "apps", "system data", "files map"])
    func pointingAtABlockMovesNothing(_ name: String) async throws {
        let s = try #require(StageStates.all.first { $0.name == name })
        for size in [Size.windowMin, Size.window, CGSize(width: 1600, height: 1000)] {
            let m = await s.model()
            let probe = StageProbe()
            let w = window(m, size, probe)
            await settle(w)
            let before = probe.frames
            let line = try #require(before[.detail], "\(name): no detail line")
            #expect(abs(line.height - DetailLineMetrics.height) <= 0.5)
            func point(_ on: Bool) {
                switch name {
                case "junk pile": m.junk.hovered = on ? PileItem.items(m.junk).first?.id : nil
                case "apps": m.apps.hovered = on ? m.apps.shown.first?.bundle.path : nil
                case "system data":
                    m.systemData.hovered = on ? m.overview.overview?.systemData.map(SystemDataModel.blocks)?.first?.id : nil
                case "files map":
                    m.files.map.hover = on ? Self.someBlock(m.files.map) : nil
                default: m.map.hover = on ? Self.someBlock(m.map) : nil
                }
            }
            point(true)
            await settle(w)
            for part in [StageProbe.Part.header, .buttons, .picture, .pictureContent, .detail] {
                #expect(probe.frames[part] == before[part], "\(name) at \(Int(size.width))x\(Int(size.height)): \(part) moved on hover")
            }
            point(false)
            await settle(w)
            for part in [StageProbe.Part.header, .buttons, .picture, .pictureContent, .detail] {
                #expect(probe.frames[part] == before[part], "\(name) at \(Int(size.width))x\(Int(size.height)): \(part) moved after hover")
            }
        }
    }

    /// A labelled block one level inside a top block, as the pointer would find it.
    @MainActor static func someBlock(_ map: MapModel) -> MapHover? {
        guard let tree = map.tree else { return nil }
        let l = MapLayoutEngine.layout(root: tree, focus: map.focus, bounds: CGRect(x: 0, y: 0, width: 600, height: 360))
        return (l.blocks.first { $0.level == 2 } ?? l.blocks.first { $0.level == 1 }).map(MapHover.init)
    }

    @Test(arguments: StageStates.all)
    func everyStateFitsEverySize(_ s: StageStates.State) async throws {
        for size in Self.sizes {
            let m = await s.model()
            // The window is made after the state, so no frame left from an earlier state can answer for it.
            let probe = StageProbe()
            let w = window(m, size, probe)
            await settle(w)
            // A fresh window per state, so the picture's frame is this state's, not one left from a page without one.
            check(w, size, probe, "\(s.name) at \(Int(size.width))x\(Int(size.height))", stage: !s.name.hasPrefix("access"), gaps: true)
        }
    }

    /// One window through a whole clean and every tab: its frame never changes.
    @Test func aWholeCleanKeepsTheFrame() async throws {
        let d = DummyDisk(DummyScenario.make(.typical256), clock: DummyClock(.instant))
        let m = AppModel(services: d.services())
        let probe = StageProbe()
        let w = window(m, Size.window, probe)
        let frame = w.frame
        var seen: [String] = []
        func step(_ name: String) async {
            await settle(w)
            seen.append(name)
            #expect(w.frame == frame, "\(name): \(w.frame) after \(seen)")
            check(w, Size.window, probe, name)
        }
        await step("start")
        for t in Tab.allCases { m.tab = t; await step("tab \(t)") }
        m.tab = .junk
        await m.junk.scan(); m.junk.tickedCommands = []; await step("pile")
        m.junk.detail = true; await step("details")
        m.junk.detail = false
        m.junk.askToClean(); await step("review")
        await m.junk.confirmClean(); await step("moved")
        await m.junk.freeNowAfterClean(); await step("freed")
        await m.junk.done(); await step("done")
        m.tab = .apps; await m.apps.appear(); await step("apps")
        if let a = m.apps.apps.first { await m.apps.openPage(a); await step("app page"); m.apps.askToRemoveApp(); await step("app review") }
        m.tab = .files; await m.files.appear(); await step("files")
        await m.files.showDuplicates(); await step("duplicates")
    }

    /// The hosting view passes no size to the window, so no content can make the window grow or set its least size.
    @Test func theHostingViewSizesNothing() {
        let h = WindowShell.host(Text("x"))
        #expect(h.sizingOptions.isEmpty)
    }

    @Test func theFrameStaysOnTheScreen() {
        let visible = NSRect(x: 0, y: 80, width: 1440, height: 820)
        let least = Size.windowMin
        // Taller than the screen and below the Dock: brought inside.
        let f = WindowShell.clamp(NSRect(x: 200, y: -300, width: 1560, height: 1250), to: visible, least: least)
        #expect(visible.contains(f))
        // Already inside: unchanged.
        let g = NSRect(x: 100, y: 200, width: Size.window.width, height: Size.window.height)
        #expect(WindowShell.clamp(g, to: visible, least: least) == g)
        // A screen smaller than the least size: the least size, at the screen's corner.
        let tiny = WindowShell.clamp(g, to: NSRect(x: 0, y: 0, width: 600, height: 400), least: least)
        #expect(tiny.size == least && tiny.origin == .zero)
        #expect(WindowShell.defaultSize(in: visible) == Size.window)
        #expect(WindowShell.defaultSize(in: NSRect(x: 0, y: 0, width: 900, height: 600)) == CGSize(width: 900, height: 600))
    }

    @Test func theDefaultIsSmallerAndAnOldSavedFrameIsNotRead() {
        #expect(Size.window == CGSize(width: 960, height: 640))
        #expect(Size.windowMin == CGSize(width: 800, height: 520))
        // Frames saved before PR 30 under "main" are not read.
        #expect(WindowShell.autosaveName != "main")
        // A saved frame larger than the screen gives way to the default; one that fits is kept.
        let visible = NSRect(x: 0, y: 70, width: 1280, height: 705)
        #expect(!WindowShell.keepsSaved(NSRect(x: 0, y: 0, width: 1200, height: 900), visible: visible))
        #expect(WindowShell.keepsSaved(NSRect(x: 40, y: 100, width: 960, height: 640), visible: visible))
    }

    @Test func theDevWindowFitsA1280By800Screen() {
        let dev = DevSettings(launch: DevLaunch(arguments: ["oortclean-dev", "--dummy"]))
        let w = DevWindowController.makeWindow(dev: dev, beside: nil, restore: false)
        #expect(w.styleMask.contains(.resizable))
        #expect(w.contentMinSize == DevWindowController.leastSize)
        #expect(w.frameAutosaveName == DevWindowController.autosaveName)
        // The panel passes no size to the window: laid out, the window keeps the default.
        w.contentView?.layoutSubtreeIfNeeded()
        #expect(w.contentView?.bounds.size == DevWindowController.defaultSize)
        // A 1280 by 800 screen: the menu bar above, the Dock below. Even a frame saved taller than the screen comes
        // back inside it, 12 pt in from each edge.
        let visible = NSRect(x: 0, y: 70, width: 1280, height: 800 - 70 - 25)
        let inner = visible.insetBy(dx: Space.s, dy: Space.s)
        let least = w.frameRect(forContentRect: NSRect(origin: .zero, size: DevWindowController.leastSize)).size
        for frame in [w.frame, NSRect(x: 900, y: -200, width: 460, height: 1400), NSRect(x: 0, y: 0, width: 600, height: 900)] {
            let f = WindowShell.clamp(frame, to: inner, least: least)
            #expect(inner.contains(f), "\(frame) became \(f)")
        }
        #expect(DevWindowController.defaultSize.height + 28 <= inner.height)
        w.close()
    }
}
