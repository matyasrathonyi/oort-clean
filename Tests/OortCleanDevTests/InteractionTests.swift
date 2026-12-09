// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The interaction rules (docs/DESIGN.md, "Interaction rules"), on hosted windows that are never shown: the window's
// buttons sit inside the sidebar panel, and a click anywhere on a tick row ticks it.

import AppKit
import OortCleanCore
@testable import OortCleanDev
@testable import OortCleanUI
import SwiftUI
import Testing

@MainActor enum Hosted {
    static func window(_ m: AppModel, _ size: CGSize, probe: StageProbe? = nil) -> NSWindow {
        let w = WindowShell.makeWindow(content: WindowShell.host(AppRoot(model: m).environment(\.stageProbe, probe)), screen: nil, restore: false)
        w.setContentSize(size)
        return w
    }

    static func settle(_ w: NSWindow) async {
        w.contentView?.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(30))
        w.contentView?.layoutSubtreeIfNeeded()
        w.displayIfNeeded()
    }

    /// Every accessibility element under the window's content, depth first, with its frame in the window's
    /// coordinates measured from the top left.
    static func elements(_ w: NSWindow) -> [(element: NSAccessibilityElementProtocol, frame: CGRect)] {
        var out: [(NSAccessibilityElementProtocol, CGRect)] = []
        func walk(_ e: Any, depth: Int) {
            guard depth < 40, let el = e as? NSAccessibilityElementProtocol else { return }
            if let f = (el as? NSAccessibilityProtocol)?.accessibilityFrame() {
                let r = w.convertFromScreen(f)
                out.append((el, CGRect(x: r.minX, y: w.frame.height - r.maxY, width: r.width, height: r.height)))
            }
            for c in (el as? NSAccessibilityProtocol)?.accessibilityChildren() ?? [] { walk(c, depth: depth + 1) }
        }
        if let v = w.contentView { for c in v.accessibilityChildren() ?? [] { walk(c, depth: 0) } }
        return out
    }

    /// A click at a point of the window (from its top left), delivered to the view AppKit finds there, as the
    /// window would deliver it if it were on screen and key.
    static func click(_ w: NSWindow, at p: CGPoint, flags: NSEvent.ModifierFlags = []) {
        let loc = NSPoint(x: p.x, y: w.frame.height - p.y)
        guard let frameView = w.contentView?.superview, let hit = frameView.hitTest(frameView.convert(loc, from: nil)) else { return }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let e = NSEvent.mouseEvent(with: type, location: loc, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                if type == .leftMouseDown { hit.mouseDown(with: e) } else { hit.mouseUp(with: e) }
            }
        }
    }
}

@MainActor @Suite struct WindowButtonsInsideThePanel {
    @Test(arguments: [Size.windowMin, Size.window])
    func theButtonsLieInsideTheSidebarPanel(_ size: CGSize) async throws {
        let d = DummyDisk(DummyScenario.make(.typical256), clock: DummyClock(.instant))
        let w = Hosted.window(AppModel(services: d.services()), size)
        await Hosted.settle(w)
        TrafficLights.place(w)
        let panel = CGRect(x: TrafficLights.panelInset, y: TrafficLights.panelInset, width: Size.pane,
                           height: w.frame.height - 2 * TrafficLights.panelInset)
        var lefts: [CGFloat] = []
        for k in TrafficLights.kinds {
            let b = try #require(w.standardWindowButton(k))
            let r = b.convert(b.bounds, to: nil)
            let top = CGRect(x: r.minX, y: w.frame.height - r.maxY, width: r.width, height: r.height)
            #expect(panel.contains(top), "\(k.rawValue) at \(top) is outside the panel \(panel) at \(size)")
            #expect(abs(top.minY - panel.minY - TrafficLights.inset) < 0.5, "\(k.rawValue): \(top.minY - panel.minY) pt from the panel's top")
            #expect(!b.isHidden)
            lefts.append(top.minX)
        }
        #expect(abs(lefts[0] - panel.minX - TrafficLights.inset) < 0.5, "close: \(lefts[0] - panel.minX) pt from the panel's left")
        #expect(lefts == lefts.sorted())
    }

    /// AppKit lays the buttons out again on a resize and on an appearance change; they come back into the panel.
    @Test func theyStayAfterAResizeAndAnAppearanceChange() async throws {
        let d = DummyDisk(DummyScenario.make(.typical256), clock: DummyClock(.instant))
        let w = Hosted.window(AppModel(services: d.services()), Size.window)
        await Hosted.settle(w)
        w.setContentSize(CGSize(width: 1200, height: 800))
        w.appearance = NSAppearance(named: .darkAqua)
        await Hosted.settle(w)
        let b = try #require(w.standardWindowButton(.closeButton))
        let r = b.convert(b.bounds, to: nil)
        #expect(abs(r.minX - TrafficLights.panelInset - TrafficLights.inset) < 0.5)
        #expect(abs(w.frame.height - r.maxY - TrafficLights.panelInset - TrafficLights.inset) < 0.5)
    }

    /// The title bar is only the panel's top strip: a point in the stage's top reaches the page, not the title bar.
    @Test func theStagesTopIsThePages() async throws {
        let d = DummyDisk(DummyScenario.make(.typical256), clock: DummyClock(.instant))
        let w = Hosted.window(AppModel(services: d.services()), Size.window)
        await Hosted.settle(w)
        let frameView = try #require(w.contentView?.superview)
        for x in [Size.pane + 40, w.frame.width / 2, w.frame.width - 40] {
            let p = NSPoint(x: x, y: w.frame.height - 20)
            let hit = frameView.hitTest(frameView.convert(p, from: nil))
            #expect(hit?.isDescendant(of: w.contentView!) == true, "x \(x): \(String(describing: hit)) took the click")
        }
    }
}

/// "Clicking anywhere here should tick and untick" (the owner, 2026-12-05). A row's press target is the whole row,
/// edge to edge and full height; nothing on top of it takes the press. Synthetic clicks do not reach SwiftUI in a
/// window that is never shown, so the target's frame is measured instead: a click at the row's far right lands in it.
@MainActor @Suite struct TickRowsAreWholeTargets {
    @Test(arguments: StageStates.tickLists)
    func theWholeRowIsTheTarget(_ s: StageState) async throws {
        let m = await s.model()
        let probe = StageProbe()
        let w = Hosted.window(m, Size.window, probe: probe)
        await Hosted.settle(w)
        #expect(!probe.rows.isEmpty, "\(s.name): no tick row was drawn")
        let picture = probe.frames[.picture]
        for (id, row) in probe.rows {
            let target = try #require(probe.targets[id], "\(s.name): a row has no press target")
            // The target is the row: its far right, its top and bottom edges and the gap between text and size.
            #expect(abs(target.minX - row.frame.minX) < 0.5 && abs(target.maxX - row.frame.maxX) < 0.5,
                    "\(s.name): the target \(target) does not span the row \(row.frame)")
            #expect(abs(target.minY - row.frame.minY) < 0.5 && abs(target.maxY - row.frame.maxY) < 0.5,
                    "\(s.name): the target \(target) is not the row's full height \(row.frame)")
            #expect(row.frame.height >= 24, "\(s.name): a row \(row.frame.height) pt high is under the 24 pt least target")
            if let picture, s.name.hasPrefix("junk") || s.name == "duplicates" {
                // In the stage's list the row reaches the box's right side, to 8 pt from it: its far right is the row's.
                #expect(abs(row.frame.maxX - (picture.maxX - Space.xs)) < 1.5,
                        "\(s.name): the row ends at \(row.frame.maxX), the box at \(picture.maxX)")
            }
        }
    }
}

/// The keyboard and Shift on a list of ticks, on the list's own logic.
@MainActor @Suite struct TickListKeys {
    @MainActor final class Fake {
        var ids = ["a", "b", "c", "d", "e"]
        var on: Set<String> = []
        var locked: Set<String> = ["d"]
        func context() -> TickListContext {
            let c = TickListContext()
            c.actions = .init(ids: { self.ids }, isTicked: { self.on.contains($0) }, canTick: { !self.locked.contains($0) },
                              toggle: { if self.on.contains($0) { self.on.remove($0) } else { self.on.insert($0) } })
            return c
        }
    }

    @Test func shiftClickTicksTheRangeToTheAnchorsState() {
        let f = Fake(), c = f.context()
        c.press("a", shift: false, keyboard: false) { f.on.insert("a") }
        c.press("e", shift: true, keyboard: false) { Issue.record("a Shift click toggles only the range") }
        #expect(f.on == ["a", "b", "c", "e"], "the row that cannot be ticked stays as it is")
    }

    @Test func arrowsMoveAndShiftArrowsTick() {
        let f = Fake(), c = f.context()
        c.press("b", shift: false, keyboard: true) { f.on.insert("b") }
        c.move(from: "b", by: 1, extend: false)
        #expect(c.request?.id == "c" && c.keyboard)
        c.move(from: "c", by: 1, extend: false)
        #expect(c.request?.id == "e", "the row that cannot be ticked is skipped")
        c.move(from: "e", by: 1, extend: false)
        #expect(c.request?.id == "e", "the last row keeps the focus")
        c.anchor = "b"
        c.move(from: "b", by: 1, extend: true)
        #expect(f.on == ["b", "c"])
    }

    @Test func commandATicksEveryRowThatCanBeTicked() {
        let f = Fake(), c = f.context()
        c.tickAll()
        #expect(f.on == ["a", "b", "c", "e"])
    }
}

/// The stage's header is the window's title bar: a press there (over its words too) reaches the drag area.
@MainActor @Suite struct HeaderMovesTheWindow {
    @Test(arguments: ["overview", "junk pile", "overview largest", "apps"])
    func aPressOnTheHeaderMovesTheWindow(_ name: String) async throws {
        let s = try #require(StageStates.all.first { $0.name == name })
        let m = await s.model()
        let probe = StageProbe()
        let w = Hosted.window(m, Size.window, probe: probe)
        await Hosted.settle(w)
        let header = try #require(probe.frames[.header])
        let fv = try #require(w.contentView?.superview)
        // Above the header, on the title, and in the header's empty right part.
        for p in [CGPoint(x: header.midX, y: 6), CGPoint(x: header.minX + 10, y: header.minY + 8),
                  CGPoint(x: header.maxX - 10, y: header.minY + 8)] {
            let hit = fv.hitTest(fv.convert(NSPoint(x: p.x, y: w.frame.height - p.y), from: nil))
            #expect(hit is DragAreaView, "\(name) at \(p) in \(header): \(String(describing: hit)) has the press")
        }
    }
}

@MainActor enum Keys {
    /// A key press as the window's key equivalents see it (SwiftUI's keyboard shortcuts), with no window on screen.
    @discardableResult
    static func press(_ w: NSWindow, _ chars: String, code: UInt16, flags: NSEvent.ModifierFlags = []) -> Bool {
        guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: w.windowNumber, context: nil, characters: chars,
                                       charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) else { return false }
        return w.performKeyEquivalent(with: e)
    }
    static func escape(_ w: NSWindow) -> Bool { press(w, "\u{1b}", code: 53) }
    static func returnKey(_ w: NSWindow) -> Bool { press(w, "\r", code: 36) }
}

/// Escape goes back one layer on every stage, whatever has the focus; at a tab's top layer it does nothing.
@MainActor @Suite struct EscapeGoesBack {
    struct Case: Sendable, CustomStringConvertible {
        var state: String
        var back: @MainActor @Sendable (AppModel) -> Bool
        var description: String { state }
    }

    nonisolated static let cases: [Case] = [
        Case(state: "overview details") { !$0.overview.detail },
        Case(state: "system data") { !$0.systemData.isOpen },
        Case(state: "overview review") { $0.junk.step == .none },
        Case(state: "junk review list") { !$0.junk.detail },
        Case(state: "junk rule") { $0.junk.openRule == nil },
        Case(state: "junk clean review") { $0.junk.step == .none },
        Case(state: "overview largest") { $0.files.lens == nil && $0.overview.detail },
        Case(state: "overview largest review") { $0.files.step == .none && $0.files.lens == .largest },
        Case(state: "overview duplicates") { $0.files.dupes == nil && $0.files.lens == nil },
        Case(state: "overview block remove") { $0.files.step == .none && $0.files.diskGoing == nil },
        Case(state: "offer") { $0.files.offer == nil && $0.files.lens == .old },
        Case(state: "apps details") { !$0.apps.detail },
        Case(state: "app page") { $0.apps.open == nil },
        Case(state: "app review") { $0.apps.step == .none },
        Case(state: "leftovers") { !$0.apps.leftoversOpen },
    ]

    @Test(arguments: cases)
    func escapeGoesBackOneLayer(_ c: Case) async throws {
        let s = try #require(StageStates.all.first { $0.name == c.state }, "no state \(c.state)")
        let m = await s.model()
        let tab = m.tab
        #expect(m.backTarget != nil, "\(c.state): nothing to go back from")
        let w = Hosted.window(m, Size.window)
        await Hosted.settle(w)
        #expect(Keys.escape(w), "\(c.state): Escape was not taken")
        await Hosted.settle(w)
        #expect(c.back(m), "\(c.state): Escape did not go back")
        #expect(m.tab == tab, "\(c.state): Escape changed the tab")
    }

    @Test(arguments: ["overview", "junk pile", "apps", "junk cleaning"])
    func atTheTopLayerEscapeDoesNothing(_ name: String) async throws {
        let s = try #require(StageStates.all.first { $0.name == name })
        let m = await s.model()
        #expect(m.backTarget == nil, "\(name): Back would close \(m.backTarget ?? "")")
    }
}

/// Return presses the filled button, except a Clean that removes at once with no list before it.
@MainActor @Suite struct ReturnPressesTheFilledButton {
    func ready(_ name: String, _ more: @MainActor (AppModel) async -> Void = { _ in }) async throws -> (AppModel, NSWindow) {
        let s = try #require(StageStates.all.first { $0.name == name })
        let m = await s.model()
        await more(m)
        let w = Hosted.window(m, Size.window)
        await Hosted.settle(w)
        return (m, w)
    }

    func pressReturn(_ w: NSWindow) async -> Bool {
        let taken = Keys.returnKey(w)
        // The press shows before its action runs (PressTiming.actionDelay).
        try? await Task.sleep(for: .milliseconds(250))
        await Hosted.settle(w)
        return taken
    }

    func confirming(_ s: JunkModel.Step) -> Bool { if case .confirming = s { return true }; return false }

    @Test func anAppsPageRemoveOpensItsList() async throws {
        let (m, w) = try await ready("app page")
        #expect(await pressReturn(w))
        #expect(confirming(m.apps.step))
    }

    @Test func duplicatesRemoveOpensItsList() async throws {
        let (m, w) = try await ready("overview duplicates") { m in
            if let g = m.files.dupes?.report?.groups.first, let state = m.files.dupes,
               let c = g.copies.first(where: { $0.path != state.keeps(g) }) { m.files.toggleDuplicate(c.path) }
        }
        #expect(await pressReturn(w))
        #expect(confirming(m.files.step))
    }

    @Test func theListsCleanRuns() async throws {
        let (m, w) = try await ready("overview largest review")
        #expect(await pressReturn(w))
        #expect(!confirming(m.files.step), "Return on the exact list runs its button")
    }

    /// One press of Junk's or the Overview's Clean removes at once: Return must never do it.
    @Test(arguments: ["junk pile", "overview"])
    func returnNeverCleansWithoutAList(_ name: String) async throws {
        let (m, w) = try await ready(name)
        let total = m.junk.total
        #expect(total > 0)
        _ = await pressReturn(w)
        #expect(m.junk.step == .none, "\(name): Return started a clean")
        #expect(m.junk.total == total)
    }
}

/// The menu bar has the shortcuts a Mac person expects, and they turn off where they do not apply.
@MainActor @Suite struct MenuBar {
    final class Target: NSObject, AppMenu.Target {
        func showSettings() {}
        func showTab(_ sender: NSMenuItem) {}
        func scanAgain(_ sender: Any?) {}
        func findInTab(_ sender: Any?) {}
        func goBack(_ sender: Any?) {}
        func checkForUpdates(_ sender: Any?) {}
    }

    func item(_ menu: NSMenu, _ title: String) -> NSMenuItem? {
        for i in menu.items {
            if i.title == title { return i }
            if let sub = i.submenu, let found = item(sub, title) { return found }
        }
        return nil
    }

    @Test func theShortcutsAreThere() throws {
        let menu = AppMenu.build(target: Target())
        let expected: [(String, String, NSEvent.ModifierFlags)] = [
            ("Settings…", ",", .command), ("Quit oort clean", "q", .command), ("Hide oort clean", "h", .command),
            ("Undo", "z", .command), ("Cut", "x", .command), ("Copy", "c", .command), ("Paste", "v", .command),
            ("Select All", "a", .command), ("Find", "f", .command),
            ("Overview", "1", .command), ("Junk", "2", .command), ("Apps", "3", .command),
            ("Back", "[", .command), ("Scan Again", "r", .command), ("Enter Full Screen", "f", [.command, .control]),
            ("Minimize", "m", .command), ("Close", "w", .command),
        ]
        for (title, key, flags) in expected {
            let i = try #require(item(menu, title), "no menu item \(title)")
            #expect(i.keyEquivalent == key && i.keyEquivalentModifierMask == flags, "\(title): \(i.keyEquivalent)")
        }
        #expect(menu.items.last?.title == "Help")
        // No item removes anything from a key alone.
        #expect(!menu.items.flatMap { $0.submenu?.items ?? [] }.contains { $0.keyEquivalent == "\u{8}" || $0.keyEquivalent == "\u{7f}" })
    }

    @Test func itemsTurnOffWhereTheyDoNotApply() async throws {
        let menu = AppMenu.build(target: Target())
        let pile = try #require(StageStates.all.first { $0.name == "junk pile" })
        let m = await pile.model()
        let back = try #require(item(menu, "Back")), find = try #require(item(menu, "Find")), scan = try #require(item(menu, "Scan Again"))
        #expect(!AppMenu.validate(back, model: m), "Back at the top layer")
        #expect(!AppMenu.validate(find, model: m), "Find where there is no search")
        #expect(AppMenu.validate(scan, model: m))
        m.junk.openRule = m.junk.report?.groups.first { !$0.items.isEmpty }?.ruleId
        #expect(AppMenu.validate(back, model: m))
        m.select(.apps)
        #expect(AppMenu.validate(find, model: m))
        m.find()
        #expect(m.apps.detail && m.apps.wantsSearchFocus)
        let junk = try #require(item(menu, "Junk"))
        #expect(AppMenu.validate(junk, model: m) && junk.state == .off)
        let settings = try #require(item(menu, "Settings…"))
        #expect(!AppMenu.validate(back, model: nil) && !AppMenu.validate(settings, model: nil))
        // Check for Updates is there, and off where there is no updater (here, as in the Dev build).
        let updates = try #require(item(menu, "Check for Updates…"))
        #expect(Updates.shared == nil && !AppMenu.validate(updates, model: m))
    }
}

/// Every control has a name VoiceOver can read: a button whose label has no words carries an accessibility label.
/// Read from the source, since the hosted window builds no accessibility tree without a client.
@Suite struct EveryControlHasALabel {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/OortCleanUI")

    @Test func noButtonIsOnlyAPicture() throws {
        var faults: [String] = []
        let files = FileManager.default.enumerator(at: Self.root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" } ?? []
        #expect(files.count > 20)
        for f in files {
            let lines = try String(contentsOf: f, encoding: .utf8).components(separatedBy: "\n")
            for (n, line) in lines.enumerated() where line.contains("PressButton(") || line.contains("Button {") || line.contains("Button(action:") {
                if line.contains("struct ") || line.trimmingCharacters(in: .whitespaces).hasPrefix("//") { continue }
                // The label: the lines until the braces opened on this line close again.
                var depth = 0, end = n
                for k in n..<min(lines.count, n + 40) {
                    depth += lines[k].filter { $0 == "{" }.count - lines[k].filter { $0 == "}" }.count
                    end = k
                    if depth <= 0 && k > n { break }
                }
                let block = lines[n...end].joined(separator: "\n")
                let after = lines[end..<min(lines.count, end + 8)].joined(separator: "\n")
                let words = block.contains("Text(") || block.contains("label") || block.contains("Label(") || block.contains("title")
                // The label may be set on the content just above the button (a pile block, an app tile), or the button
                // may stand behind an element that carries it (a tick row's target).
                let before = lines[max(0, n - 6)..<n].joined(separator: "\n")
                let named = block.contains("accessibilityLabel") || after.contains("accessibilityLabel")
                    || before.contains("accessibilityLabel") || after.contains("accessibilityHidden(true)")
                if !words && !named { faults.append("\(f.lastPathComponent):\(n + 1)") }
            }
        }
        #expect(faults.isEmpty, "buttons with no words and no accessibility label: \(faults)")
    }
}

/// Hover (docs/DESIGN.md section 9): nothing floats over a picture. The block pointed at is outlined and the detail
/// line under the picture says its name, kind, one sentence when there is one, and size; VoiceOver reads the same
/// words for the same block.
@MainActor @Suite struct HoverTellsInTheDetailLine {
    @Test func anAppsLineSaysLastOpenedOnlyWhenItIsKnown() async throws {
        let m = try #require(await StageStates.all.first { $0.name == "apps" }?.model())
        let a = try #require(m.apps.shown.first)
        let unknown = AppTile.detail(a, lastUsed: nil)
        #expect(unknown.sentence == nil)
        #expect(unknown.name == a.bundle.name)
        #expect(unknown.size == Format.bytes(a.trueSize))
        let known = AppTile.detail(a, lastUsed: Date(timeIntervalSince1970: 1_780_000_000))
        #expect(known.sentence?.hasPrefix("Last opened ") == true)
        #expect(known.accessibilityLabel == "\(a.bundle.name), \(Format.bytes(a.trueSize))")
    }

    @Test func aPileLineNamesTheWholeRule() async throws {
        let m = try #require(await StageStates.all.first { $0.name == "junk pile" }?.model())
        let item = try #require(PileItem.items(m.junk).first)
        let g = try #require(m.junk.report?.groups.first { $0.ruleId == item.id })
        let d = try #require(PileItem.detail(m.junk, rule: item.id))
        #expect(d.name == g.title)
        #expect(d.size == Format.bytes(item.bytes))
        #expect(d.kind == (item.ticked ? "Ticked" : "Not ticked"))
        // "It does not." says nothing on its own: no sentence then.
        #expect(PileItem.firstSentence("It does not. The person put these here.") == nil)
        #expect(PileItem.firstSentence("Xcode builds them again the next time the project is built or opened.") != nil)
    }

    @Test func voiceOverReadsTheLinesWordsOnTheMap() throws {
        let v = MapNSView(frame: CGRect(x: 0, y: 0, width: 864, height: 520))
        let tree = MapSamples.synthetic(blocks: 300)
        v.update(tree: tree, version: 1, arrival: .instant, focus: tree.id, dark: false, reduceMotion: false)
        let tops = try #require(v.accessibilityChildren() as? [MapElement])
        #expect(!tops.isEmpty)
        for e in tops {
            #expect(e.accessibilityLabel() == e.block.detail.accessibilityLabel)
            #expect(e.accessibilityHelp() == e.block.detail.accessibilityHelp)
        }
    }

    @Test func theMapsSentencesReadAsSentences() {
        for k in [MapKind.yourFiles, .developer, .apps, .system, .canGo, .held, .notVisible] {
            let s = MapFolders.place(k)
            #expect(s.hasSuffix("."), "\(k): \(s)")
            #expect(!s.contains(" tab"), "\(k): \(s) names a tab instead of saying where")
        }
        #expect(MapFolders.place(.developer) == "Build leftovers are in Junk.")
    }
}
