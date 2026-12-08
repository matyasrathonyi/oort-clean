// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The window's buttons after a title change and on a real show: the window made as the app makes it, titled in the
// app's order ("oort clean", then "oort clean Dev" once it is shown), ordered in, closed and ordered in again. On
// macOS 27.2 a title change ran AppKit's own placing of the buttons after ours, and the zoom button kept AppKit's
// place (11 pt higher, 5 pt left) until the next key change. The shown window is fully transparent and never key.

import AppKit
import OortCleanCore
@testable import OortCleanDev
@testable import OortCleanUI
import SwiftUI
import Testing

@MainActor @Suite(.serialized) struct WindowButtonsAfterATitleAndAShow {
    static func window() -> NSWindow {
        let d = DummyDisk(DummyScenario.make(.typical256), clock: DummyClock(.instant))
        let w = WindowShell.makeWindow(content: WindowShell.host(AppRoot(model: AppModel(services: d.services()))),
                                       screen: nil, restore: false)
        w.isReleasedWhenClosed = false
        w.title = "oort clean"
        return w
    }

    /// Lets the run loop turn, as the app's does between events.
    static func turn() {
        for _ in 0..<3 { RunLoop.main.run(until: Date().addingTimeInterval(0.03)) }
    }

    /// The three buttons share one line, the panel's inset below its top, and stand at the pitch from its left.
    static func expectInRow(_ w: NSWindow, _ step: String) throws {
        let top = TrafficLights.panelInset + TrafficLights.inset
        for (i, k) in TrafficLights.kinds.enumerated() {
            let b = try #require(w.standardWindowButton(k))
            let r = b.convert(b.bounds, to: nil)
            let y = w.frame.height - r.maxY
            #expect(abs(y - top) < 0.5, "\(step): button \(k.rawValue) is \(y) pt from the window's top, not \(top)")
            let x = top + CGFloat(i) * TrafficLights.pitch
            #expect(abs(r.minX - x) < 0.5, "\(step): button \(k.rawValue) is \(r.minX) pt from the window's left, not \(x)")
        }
    }

    @Test func aTitleChangeLeavesTheButtonsInTheRow() throws {
        let w = Self.window()
        w.title = "oort clean Dev"
        Self.turn()
        try Self.expectInRow(w, "titled, never shown")
    }

    @Test func theFirstShowAndAReopenLeaveTheButtonsInTheRow() throws {
        let w = Self.window()
        w.alphaValue = 0
        w.orderFront(nil)
        w.title = "oort clean Dev"
        Self.turn()
        #expect(w.isVisible)
        try Self.expectInRow(w, "first show")
        w.close()
        Self.turn()
        w.orderFront(nil)
        Self.turn()
        try Self.expectInRow(w, "shown again")
        w.title = "oort clean"
        Self.turn()
        try Self.expectInRow(w, "shown again, titled again")
        w.orderOut(nil)
    }
}
