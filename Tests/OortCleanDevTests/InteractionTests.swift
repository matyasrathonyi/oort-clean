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
