// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The updater in Settings, About (docs/RELEASE.md, "Updates"), without Sparkle: the released app makes `Updates` at
// launch, before its window, and Sparkle connects to it a moment later and pushes every change in. Settings shows
// the updater from the first frame and follows each change while it is open. On hosted windows that are never shown.

import AppKit
import Observation
@testable import OortCleanDev
@testable import OortCleanUI
import SwiftUI
import Testing

@MainActor @Suite struct UpdatesInSettings {
    func about(_ u: Updates) async throws -> NSWindow {
        let s = try #require(StageStates.all.first { $0.name == "settings" })
        let m = await s.model()
        let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 720, height: 640), styleMask: [.titled],
                         backing: .buffered, defer: false)
        w.contentView = NSHostingView(rootView: AboutSection(model: m.settings, updates: u, open: { _ in }))
        await Hosted.settle(w)
        return w
    }

    /// Every text the window's accessibility elements carry, one element per line.
    func texts(_ w: NSWindow) -> String {
        Hosted.elements(w).map { e in
            let p = e.element as? NSAccessibilityProtocol
            return [p?.accessibilityLabel(), p?.accessibilityValue() as? String, p?.accessibilityTitle()]
                .compactMap { $0 }.joined(separator: " ")
        }.joined(separator: "\n")
    }

    /// Opened in the first second, before Sparkle has started: the switch and the Updates row are there, and nothing
    /// says the copy does not update.
    @Test func settingsShowsTheUpdaterBeforeSparkleStarts() async throws {
        let u = Updates(automatic: true, lastChecked: nil)
        let w = try await about(u)
        let t = texts(w)
        #expect(t.contains("Check for updates automatically"), "no switch in:\n\(t)")
        #expect(t.contains("Not checked yet."), "no Updates row in:\n\(t)")
        #expect(!t.contains("does not update itself"))
        #expect(!u.canCheck, "Check now is on before Sparkle has started")
        u.check()  // connected to nothing: does nothing
        withExtendedLifetime(w) {}
    }

    /// Sparkle's changes reach the open Settings: the last check's line and Check now follow them.
    @Test func theRowFollowsSparkleWhileSettingsIsOpen() async throws {
        let u = Updates(automatic: true, lastChecked: nil)
        var checks = 0
        u.connect(setAutomatic: { _ in }, check: { checks += 1 })
        let w = try await about(u)
        #expect(texts(w).contains("Not checked yet."))
        u.refresh(automatic: true, canCheck: true, lastChecked: Date())
        await Hosted.settle(w)
        let t = texts(w)
        #expect(t.contains("Last checked"), "the line did not follow Sparkle:\n\(t)")
        #expect(!t.contains("Not checked yet."))
        #expect(u.canCheck)
        u.check()
        #expect(checks == 1)
        withExtendedLifetime(w) {}
    }

    /// What Settings reads is observed: each change Sparkle pushes in tells SwiftUI, and the same values do not.
    @Test func everyValueSettingsReadsIsObserved() {
        let u = Updates(automatic: true, lastChecked: nil)
        final class Flag: @unchecked Sendable { var on = false }
        func changes(_ read: @escaping () -> Void, _ act: () -> Void) -> Bool {
            let changed = Flag()
            withObservationTracking(read) { changed.on = true }
            act()
            return changed.on
        }
        #expect(changes({ _ = u.canCheck }) { u.refresh(automatic: true, canCheck: true, lastChecked: nil) })
        #expect(changes({ _ = u.checkedLine }) { u.refresh(automatic: true, canCheck: true, lastChecked: Date()) })
        #expect(changes({ _ = u.automatic }) { u.refresh(automatic: false, canCheck: true, lastChecked: u.lastChecked) })
        let same = u.lastChecked
        #expect(!changes({ _ = (u.automatic, u.canCheck, u.lastChecked) }) {
            u.refresh(automatic: false, canCheck: true, lastChecked: same)
        }, "the same values redraw Settings")
    }

    /// The switch moved before Sparkle started is handed to it when it connects; moved after, it goes straight there.
    @Test func aSwitchMovedEarlyReachesSparkle() {
        let u = Updates(automatic: true, lastChecked: nil)
        u.setAutomatic(false)
        var told: [Bool] = []
        u.connect(setAutomatic: { told.append($0) }, check: {})
        #expect(told == [false])
        u.setAutomatic(true)
        #expect(told == [false, true] && u.automatic)
        let untouched = Updates(automatic: true, lastChecked: nil)
        var none: [Bool] = []
        untouched.connect(setAutomatic: { none.append($0) }, check: {})
        #expect(none.isEmpty, "an unmoved switch writes Sparkle's preference")
    }
}

@Suite struct ThePrivacySentence {
    /// The words under the switch are SPEC section 7's, which the website takes too.
    @Test @MainActor func settingsAndTheSpecSayTheSame() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let spec = try String(contentsOf: repo.appendingPathComponent("docs/SPEC.md"), encoding: .utf8)
        let flat = spec.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        #expect(flat.contains("\"\(Updates.promise)\""), "SPEC section 7 and Updates.promise differ")
        #expect(Updates.promise.contains("version") && Updates.promise.contains("languages")
                && Updates.promise.contains("internet address") && Updates.promise.contains("github.com"))
    }
}
