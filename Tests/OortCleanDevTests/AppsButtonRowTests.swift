// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// Apps' quiet "Runs in the background" is in the button row whenever the row holds every label whole (the owner,
// 2026-12-08: "why is this on a different line"): at the row's trailing end, or after "Look again" when the filled
// "Review leftovers" holds that end. Only when the row cannot hold it whole (the least window with Details open) does
// it sit at the end of the detail line, and then no label of the row is cut. In hosted windows that are never shown,
// on dummy Macs.

import AppKit
import OortCleanCore
@testable import OortCleanDev
@testable import OortCleanUI
import SwiftUI
import Testing

@MainActor @Suite(.serialized) struct AppsButtonRowTests {
    static let background = "Runs in the background"
    /// Leftovers of 2.65 GB (filled "Review leftovers") and of 244 KB (quiet), with Details closed and open.
    nonisolated static let states = ["apps", "apps details", "apps small leftovers", "apps small leftovers details"]
    /// The default window and wider ones: the large window of the window pass and a short wide one.
    nonisolated static let roomy: [CGSize] = [Size.window, CGSize(width: 1400, height: 560), CGSize(width: 1600, height: 1000)]

    struct Case: CustomTestStringConvertible, Sendable {
        var state: String
        var size: CGSize
        var testDescription: String { "\(state) \(Int(size.width))x\(Int(size.height))" }
    }

    nonisolated static let roomyCases = states.flatMap { s in roomy.map { Case(state: s, size: $0) } }

    func drawn(_ name: String, _ size: CGSize) async throws -> (StageProbe, NSWindow, AppModel) {
        let m = try await #require(StageStates.all.first { $0.name == name }).model()
        m.tab = .apps
        let probe = StageProbe()
        let w = Hosted.window(m, size, probe: probe)
        await Hosted.settle(w)
        return (probe, w, m)
    }

    /// A quiet button's width with its whole label.
    func whole(_ title: String) -> CGFloat {
        NSHostingView(rootView: QuietButton(title: title) {}.fixedSize()).fittingSize.width
    }

    @Test(arguments: roomyCases)
    func inTheButtonRowAtTheDefaultWidthAndWider(_ c: Case) async throws {
        let (probe, w, m) = try await drawn(c.state, c.size)
        let row = try #require(probe.frames[.buttons], "\(c): no button row")
        let found = probe.quietButtons.filter { $0.title == Self.background }
        #expect(found.count == 1, "\(c): \(found.count) of \"\(Self.background)\", buttons: \(probe.quietButtons.map(\.title))")
        let b = try #require(found.first)
        #expect(row.insetBy(dx: -1, dy: -1).contains(b.frame), "\(c): at \(b.frame), the row at \(row)")
        #expect(b.frame.width >= whole(b.title) - 0.5, "\(c): cut to \(b.frame.width) of \(whole(b.title))")
        let inRow = probe.quietButtons.filter { row.insetBy(dx: -1, dy: -1).contains($0.frame) }
        let look = try #require(inRow.first { $0.title == "Look again" }, "\(c): no Look again in the row")
        if m.apps.leftoverBytes >= LeftoversPane.small {
            // The filled "Review leftovers" holds the row's end: it follows "Look again", the last quiet button.
            #expect(b.frame.minX > look.frame.maxX, "\(c): before Look again")
            #expect(inRow.allSatisfy { $0.frame.maxX <= b.frame.maxX + 0.5 }, "\(c): not the last quiet button")
            #expect(b.frame.maxX < row.maxX - Space.m, "\(c): at the row's end, where the filled button is")
        } else {
            // Nothing filled: the row's trailing end.
            #expect(abs(b.frame.maxX - row.maxX) < 1, "\(c): ends at \(b.frame.maxX), the row at \(row.maxX)")
            #expect(inRow.filter { $0.title != Self.background }.allSatisfy { $0.frame.maxX < b.frame.minX },
                    "\(c): another quiet button after it")
        }
        withExtendedLifetime(w) {}
    }

    /// At the least window, Details open or not: every quiet button keeps its whole label, "Runs in the background" is
    /// drawn once, in the row or on the detail line, and the row keeps Details and "Look again" whole.
    @Test(arguments: states)
    func noLabelIsCutAtTheLeastWidth(_ name: String) async throws {
        let (probe, w, _) = try await drawn(name, Size.windowMin)
        let row = try #require(probe.frames[.buttons], "\(name): no button row")
        #expect(probe.quietButtons.filter { $0.title == Self.background }.count == 1,
                "\(name): buttons: \(probe.quietButtons.map(\.title))")
        for b in probe.quietButtons {
            #expect(b.frame.width >= whole(b.title) - 0.5, "\(name): \"\(b.title)\" is \(b.frame.width) wide of \(whole(b.title))")
        }
        let inRow = probe.quietButtons.filter { row.insetBy(dx: -1, dy: -1).contains($0.frame) }.map(\.title)
        #expect(inRow.contains("Look again") && (inRow.contains("Details") || inRow.contains("Hide details")), "\(name): \(inRow)")
        withExtendedLifetime(w) {}
    }

    /// The button the row adds or loses never moves the buttons before it: "Details" and "Look again" are where they
    /// were with Details closed, at every size.
    @Test(arguments: [Size.windowMin, Size.window, CGSize(width: 1400, height: 560)])
    func theQuietButtonsBeforeItStayPut(_ size: CGSize) async throws {
        for (closed, open) in [("apps", "apps details"), ("apps small leftovers", "apps small leftovers details")] {
            let (p1, w1, _) = try await drawn(closed, size)
            let (p2, w2, _) = try await drawn(open, size)
            let a = try #require(p1.quietButtons.first { $0.title == "Details" })
            let b = try #require(p2.quietButtons.first { $0.title == "Hide details" })
            #expect(abs(a.frame.minX - b.frame.minX) < 0.5 && abs(a.frame.midY - b.frame.midY) < 0.5, "\(closed) at \(size)")
            withExtendedLifetime((w1, w2)) {}
        }
    }

    /// The rule's own sums agree with the row as drawn: the widths it adds up are the widths the buttons take.
    @Test func theRuleMeasuresWhatTheRowDraws() {
        for title in ["Details", "Hide details", "Look again", Self.background, "Review leftovers 244 KB"] {
            let measured = ButtonRowFit.quietWidth(title)
            #expect(measured >= whole(title) && measured <= whole(title) + 2, "\(title): \(measured) for \(whole(title))")
        }
        let filled = NSHostingView(rootView: FilledButton(title: "Review leftovers 2.65 GB") {}.fixedSize()).fittingSize.width
        let measured = ButtonRowFit.filledWidth("Review leftovers 2.65 GB")
        #expect(measured >= filled && measured <= filled + 2, "filled: \(measured) for \(filled)")
    }
}
