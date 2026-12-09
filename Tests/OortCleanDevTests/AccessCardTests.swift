// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The first open (SPEC section 8, the owner's decision of 2026-12-09): a card over the app explains Full Disk Access.
// On hosted windows that are never shown: the card is inside the window at every size, nothing under it is pressed,
// Return allows full access, and Escape never passes the gate before a choice is made.

import AppKit
@testable import OortCleanDev
@testable import OortCleanUI
import SwiftUI
import Testing

@MainActor @Suite struct AccessCardOverTheApp {
    nonisolated static let states = ["access choice", "access waiting", "access open again", "access again"]
    static let sizes: [CGSize] = [Size.windowMin, Size.window, CGSize(width: 1600, height: 1000), CGSize(width: 1400, height: 560)]

    func ready(_ name: String, _ size: CGSize = Size.window) async throws -> (AppModel, NSWindow, StageProbe) {
        let s = try #require(StageStates.all.first { $0.name == name }, "no state \(name)")
        let m = await s.model()
        let probe = StageProbe()
        let w = Hosted.window(m, size, probe: probe)
        await Hosted.settle(w)
        return (m, w, probe)
    }

    /// After a key or a click: the press shows before its action runs (PressTiming.actionDelay). With `until`, it
    /// waits for that state, up to 5 s, so a Mac under load makes the test slower, never wrong.
    func settleAfterPress(_ w: NSWindow, until done: (() -> Bool)? = nil) async {
        try? await Task.sleep(for: .milliseconds(250))
        await Hosted.settle(w)
        guard let done else { return }
        let end = ContinuousClock.now + .seconds(5)
        while !done(), ContinuousClock.now < end {
            try? await Task.sleep(for: .milliseconds(50))
            await Hosted.settle(w)
        }
    }

    /// Every state of the card is whole inside the window, with room around it, in the window's middle, at the least
    /// size, the default, a large and a short wide window. The window keeps its size.
    @Test(arguments: states)
    func theCardIsInsideTheWindowAtEverySize(_ name: String) async throws {
        for size in Self.sizes {
            let (m, w, probe) = try await ready(name, size)
            let what = "\(name) at \(Int(size.width))x\(Int(size.height))"
            let bounds = try #require(w.contentView?.bounds)
            #expect(bounds.size == size, "\(what): the window became \(bounds.size)")
            let card = try #require(probe.frames[.card], "\(what): no card")
            #expect(bounds.insetBy(dx: Space.l, dy: Space.l).contains(card), "\(what): the card \(card) leaves \(bounds.size)")
            #expect(abs(card.width - AccessCard.width) <= 0.5, "\(what): the card is \(card.width) pt wide")
            #expect(abs(card.midX - bounds.midX) <= 1 && abs(card.midY - bounds.midY) <= 1, "\(what): the card \(card) is not in the middle")
            // The app shows under it: its stage is laid out.
            #expect(probe.frames[.header] != nil, "\(what): no page under the card")
            m.access.back()
        }
    }

    /// Full access is the one filled button: the card's quiet buttons are the other answers, never "Allow full
    /// access" (the owner, 2026-12-09; before, the two choices had equal weight and neither was filled).
    @Test(arguments: [("access choice", ["Ask me folder by folder"]), ("access again", ["Allow Documents", "Not now"]),
                      ("access waiting", ["Back", "Open System Settings"])])
    func theOtherAnswersAreQuiet(_ name: String, _ quiet: [String]) async throws {
        // The window is kept to the end: a quiet button that leaves the window is forgotten by the probe.
        let (m, w, probe) = try await ready(name)
        let card = try #require(probe.frames[.card])
        let onCard = probe.quietButtons.filter { card.contains($0.frame) }.map(\.title)
        #expect(onCard.sorted() == quiet.sorted(), "\(name): \(onCard); card \(card)")
        #expect(!probe.quietButtons.contains { $0.title == "Allow full access" || $0.title == "Open again" })
        m.access.back()
        withExtendedLifetime(w) {}
    }

    /// Return presses the filled button: the card goes to its waiting state, and the Scan under the card does not run.
    @Test func returnAllowsFullAccess() async throws {
        let (m, w, _) = try await ready("access choice")
        #expect(Keys.returnKey(w), "Return was not taken")
        await settleAfterPress(w, until: { m.access.screen == .waiting })
        #expect(m.access.screen == .waiting)
        #expect(!m.scanAsked, "Return reached the Scan under the card")
        m.access.back()
    }

    /// At the first open one of the two choices is the way in: Escape does not close the card, and from the waiting
    /// state it only goes back to the choice.
    @Test func escapeNeverPassesTheGateBeforeAChoice() async throws {
        let (m, w, _) = try await ready("access choice")
        #expect(!m.access.canClose)
        _ = Keys.escape(w)
        await settleAfterPress(w)
        #expect(m.access.screen == .choice, "Escape closed the card at the first open")
        m.access.chooseFull()
        await Hosted.settle(w)
        #expect(Keys.escape(w), "Escape was not taken in the waiting state")
        await settleAfterPress(w, until: { m.access.screen == .choice })
        #expect(m.access.screen == .choice, "Escape left the waiting state for \(m.access.screen)")
        #expect(m.access.record.choice == nil && !m.scanAsked)
    }

    /// Opened again later, with a choice made: Escape is "Not now".
    @Test func escapeClosesTheCardOpenedAgain() async throws {
        let (m, w, _) = try await ready("access again")
        #expect(m.access.canClose)
        #expect(Keys.escape(w), "Escape was not taken")
        await settleAfterPress(w, until: { m.access.screen == .none })
        #expect(m.access.screen == .none)
    }

    /// Nothing under the card takes a press. The Overview's header is an AppKit view that moves the window; under the
    /// card a press at its place does not reach it, and once the card is gone the same press does, so the check is
    /// not passing on a miss.
    @Test func nothingUnderTheCardTakesAPress() async throws {
        let (m, w, probe) = try await ready("access choice")
        let header = try #require(probe.frames[.header])
        let card = try #require(probe.frames[.card])
        let fv = try #require(w.contentView?.superview)
        // On the header's figure, under the veil's own top band and beside the card.
        let p = CGPoint(x: header.minX + 10, y: header.maxY - Space.l - 20)
        #expect(p.y > Size.titleBar && !card.contains(p), "the point \(p) is not on the header alone; header \(header), card \(card)")
        func hit() -> NSView? { fv.hitTest(fv.convert(NSPoint(x: p.x, y: w.frame.height - p.y), from: nil)) }
        #expect(!(hit() is DragAreaView), "a press under the card reached the page's header")
        m.access.chooseFolders()
        await settleAfterPress(w, until: { m.access.screen == .none })
        #expect(m.access.screen == .none)
        #expect(hit() is DragAreaView, "without the card the header does not take the press: \(String(describing: hit()))")
    }

    /// The veil's top band moves the window, as the stage's header does, so the window can be moved while the card is up.
    @Test func theVeilsTopBandMovesTheWindow() async throws {
        let (_, w, _) = try await ready("access choice")
        let fv = try #require(w.contentView?.superview)
        let p = CGPoint(x: Size.window.width - 80, y: 10)
        let hit = fv.hitTest(fv.convert(NSPoint(x: p.x, y: w.frame.height - p.y), from: nil))
        #expect(hit is DragAreaView, "\(String(describing: hit)) has the press")
    }
}

/// What VoiceOver gets, read from the source, since the hosted window builds no accessibility tree without a client
/// (as `EveryControlHasALabel`): the app under the card is hidden from it, the card is modal, its titles are headers
/// and the picture of System Settings says its step in words.
@Suite struct AccessCardForVoiceOver {
    static let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/OortCleanUI/Views/AccessView.swift")

    @Test func theCardIsModalAndTheAppUnderItIsHidden() throws {
        let text = try String(contentsOf: Self.source, encoding: .utf8)
        for needle in [".accessibilityHidden(gate)", ".disabled(gate)", ".allowsHitTesting(!gate)", ".accessibilityAddTraits(.isModal)",
                       ".accessibilityAddTraits(.isHeader)", ".accessibilityLabel(AccessModel.pictureLabel)"] {
            #expect(text.contains(needle), "\(needle) is gone from AccessView.swift")
        }
    }

    @Test @MainActor func thePictureSaysItsStepInWords() {
        #expect(AccessModel.pictureLabel == "In the list, find oort clean and turn its switch on.")
    }
}
