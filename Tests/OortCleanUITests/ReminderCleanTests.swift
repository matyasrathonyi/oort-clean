// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The low-disk reminder's "Clean junk" (docs/MENU-BAR.md): its press brings the app forward at Junk, ready, with only
// the ticked rebuildable rules and the Clean button in focus. The link it uses cannot clean, tick or review anything:
// only the person's own press in the window starts the clean.

import Foundation
import OortCleanCore
@testable import OortCleanUI
import Testing

@MainActor @Suite struct ReminderCleanTests {
    func place(_ s: String) -> LinkTarget? { AppLink.target(URL(string: s)!, scheme: "oortclean") }

    @Test func junkReadyIsAPlaceAndNothingMore() {
        #expect(place("oortclean://junk-ready") == .junkReady)
        #expect(place("oortclean://JUNK-READY/") == .junkReady)
        #expect(place("oortclean://junk-ready?clean=1") == nil)
        #expect(place("oortclean://junk-ready#now") == nil)
        #expect(place("oortclean://junk-ready/Users/x") == nil)
        #expect(place("oortclean-dev://junk-ready") == nil)
        // Not a tab: an agent's hand_to_person cannot name it.
        #expect(AppLink.tab(URL(string: "oortclean://junk-ready")!, scheme: "oortclean") == nil)
        #expect(AppLink.place(URL(string: "oortclean://junk-ready")!, scheme: "oortclean") == nil)
        #expect(place("oortclean://settings") == .place(.settings) && place("oortclean://junk") == .place(.tab(.junk)))
    }

    func home() -> TempHome {
        let t = TempHome()
        t.write("Library/Caches/com.example.browser/cache.db", bytes: 300_000)
        t.write("Library/Application Support/Google/Chrome/Default/History", bytes: 200_000)
        return t
    }

    /// Arriving from the reminder: Junk, its top layer, nothing cleaned, history unticked even if the person had
    /// ticked it, the rebuildable ticks kept, and the Clean button asked to take focus.
    @Test func arrivingReadyCleansNothingAndLeavesOnlyRebuildableTicks() async throws {
        let t = home()
        let m = AppModel(services: try services(t))
        await m.junk.scan()
        let h = try #require(m.junk.report?.groups.first { $0.ruleId == "chrome-history" })
        m.junk.toggleGroup(h)
        #expect(h.items.allSatisfy(m.junk.isTicked))
        m.junk.detail = true
        m.openSettings()
        m.arrive(.junkReady)
        #expect(m.place == .tab(.junk))
        #expect(!m.junk.detail && m.junk.openRule == nil)
        #expect(m.junk.readyFromReminder)
        #expect(h.items.allSatisfy { !m.junk.isTicked($0) })
        #expect(m.junk.ticked.contains { $0.hasPrefix("user-caches") })
        #expect(m.junk.step == .none)
        #expect(t.exists("Library/Caches/com.example.browser/cache.db"))
        #expect(t.exists("Library/Application Support/Google/Chrome/Default/History"))
        // The plan the person's press would run holds only rebuildable rules.
        let plan = try #require(m.junk.plan())
        #expect(!plan.items.isEmpty && plan.items.allSatisfy { !m.junk.isOwnData($0.ruleId) })
        // The person's press in the window cleans; afterwards the ready state is over.
        await m.junk.clean(from: .junk)
        #expect(!t.exists("Library/Caches/com.example.browser/cache.db"))
        #expect(t.exists("Library/Application Support/Google/Chrome/Default/History"))
        #expect(!m.junk.readyFromReminder)
    }

    /// Arriving while a clean runs changes nothing of it.
    @Test func arrivingDuringACleanTouchesNothing() async throws {
        let t = home()
        let m = AppModel(services: try services(t))
        await m.junk.scan()
        m.junk.step = .cleaning
        let ticked = m.junk.ticked
        m.arrive(.junkReady)
        #expect(m.junk.step == .cleaning && m.junk.ticked == ticked && !m.junk.readyFromReminder)
    }

    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// The app's link handler only chooses a place; no link path reaches a clean, a free or a put-back.
    @Test func theLinkHandlerNeverCleans() throws {
        let main = try String(contentsOf: Self.repo.appendingPathComponent("App/main.swift"), encoding: .utf8)
        let start = try #require(main.range(of: "func application(_ application: NSApplication, open urls: [URL])"))
        let body = String(main[start.upperBound...].prefix(900))
        let end = body.range(of: "\n    }\n").map { String(body[..<$0.lowerBound]) } ?? body
        for w in ["clean(", "confirmClean", "askToClean", "run(", "freeNow", "putBack", "toggle", "ticked"] {
            #expect(!end.contains(w), "the link handler names \(w)")
        }
        #expect(end.contains("arrive("))
        let arrive = try String(contentsOf: Self.repo.appendingPathComponent("Sources/OortCleanUI/Views/RootView.swift"), encoding: .utf8)
        let a = try #require(arrive.range(of: "public func arrive(_ target: LinkTarget)"))
        let rest = String(arrive[a.upperBound...])
        let abody = rest.range(of: "\n    }\n").map { String(rest[..<$0.lowerBound]) } ?? rest
        for w in ["clean(", "confirmClean", "askToClean", ".run(", "freeNow", "putBack"] {
            #expect(!abody.contains(w), "arrive names \(w)")
        }
    }
}
