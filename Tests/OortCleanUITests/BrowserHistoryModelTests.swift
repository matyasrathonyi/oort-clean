// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// Browser history in Junk (docs/RULES.md, "Browser history"): never part of the one-press Clean unless the person
// ticked it; when ticked, the exact list comes first, with "This cannot be undone." unless removed things are kept;
// Safari and Firefox get a row that opens the browser instead.

import Foundation
import OortCleanCore
@testable import OortCleanUI
import Testing

@MainActor @Suite struct BrowserHistoryModelTests {
    static let data = "Library/Application Support/Google/Chrome"

    func home() -> TempHome {
        let t = TempHome()
        t.write("Library/Caches/Google/Chrome/Default/Cache/Cache_Data/f_000001", bytes: 300_000)
        t.write("\(Self.data)/Default/History", bytes: 200_000)
        t.write("\(Self.data)/Default/History-journal", bytes: 8_192)
        t.write("\(Self.data)/Default/Cookies", bytes: 20_000)
        t.write("\(Self.data)/Default/Bookmarks", bytes: 2_000)
        t.write("\(Self.data)/Default/Login Data", bytes: 40_000)
        return t
    }

    func history(_ m: JunkModel) throws -> JunkGroup { try #require(m.report?.groups.first { $0.ruleId == "chrome-history" }) }

    /// The one press cleans the cache and never history: it is not ticked, so it is not in the plan.
    @Test func theOnePressNeverTakesHistory() async throws {
        let t = home()
        let m = JunkModel(services: try services(t))
        await m.scan()
        let h = try history(m)
        #expect(h.items.count == 2 && h.items.allSatisfy { !m.isTicked($0) && m.canTick($0) })
        #expect(m.sections.map(\.name).contains("Browser history"))
        #expect(m.plan()?.items.contains { $0.ruleId == "chrome-history" } == false)
        await m.clean()
        guard case .freed = m.step else { Issue.record("not cleaned: \(m.step)"); return }
        #expect(!t.exists("Library/Caches/Google/Chrome/Default/Cache"))
        #expect(t.exists("\(Self.data)/Default/History") && t.exists("\(Self.data)/Default/History-journal"))
    }

    /// Ticking History ticks its journal with it, and unticking takes both off: the two go together.
    @Test func historyAndItsJournalAreTickedTogether() async throws {
        let t = home()
        let m = JunkModel(services: try services(t))
        await m.scan()
        let h = try history(m)
        let db = try #require(h.items.first { $0.path.hasSuffix("/History") })
        let journal = try #require(h.items.first { $0.path.hasSuffix("/History-journal") })
        m.toggle(db)
        #expect(m.isTicked(db) && m.isTicked(journal))
        m.toggle(journal)
        #expect(!m.isTicked(db) && !m.isTicked(journal))
        #expect(m.title(db) == "Default / History")
    }

    /// Ticked, history is the person's own data: the press shows the exact list first, with "This cannot be undone.",
    /// and only the person's second press removes it. Cookies, bookmarks and passwords stay.
    @Test func tickedHistoryShowsTheListFirst() async throws {
        let t = home()
        let m = JunkModel(services: try services(t))
        await m.scan()
        m.toggleGroup(try history(m))
        await m.clean()
        guard case .confirming(let plan) = m.step else { Issue.record("no list shown: \(m.step)"); return }
        #expect(plan.items.contains { $0.path.hasSuffix("/Default/History") })
        let sentence = m.reviewSentence(plan)
        #expect(sentence.contains("This cannot be undone."), "\(sentence)")
        #expect(sentence.contains("browser history"), "\(sentence)")
        #expect(t.exists("\(Self.data)/Default/History"))   // nothing moved before the second press
        await m.confirmClean()
        #expect(!t.exists("\(Self.data)/Default/History") && !t.exists("\(Self.data)/Default/History-journal"))
        for kept in ["Cookies", "Bookmarks", "Login Data"] { #expect(t.exists("\(Self.data)/Default/\(kept)"), "lost \(kept)") }
    }

    /// With "Keep removed things for 7 days" on, the list still comes first and says it can be put back.
    @Test func withHoldingOnTheListSaysItCanBePutBack() async throws {
        let t = home()
        let m = JunkModel(services: try services(t))
        m.services.keepsRemoved = true
        await m.scan()
        m.toggleGroup(try history(m))
        await m.clean()
        guard case .confirming(let plan) = m.step else { Issue.record("no list shown: \(m.step)"); return }
        let sentence = m.reviewSentence(plan)
        #expect(!sentence.contains("cannot be undone"), "\(sentence)")
        #expect(sentence.contains("put back"), "\(sentence)")
    }

    /// Settings cannot make history ticked by default: its switch is fixed, with the reason.
    @Test func settingsCannotTickHistoryByDefault() async throws {
        let t = home()
        let m = JunkModel(services: try services(t))
        await m.scan()
        m.setDefaultTick("chrome-history", true, ruleDefault: false)
        #expect(try history(m).items.allSatisfy { !m.isTicked($0) })
        #expect(m.services.prefs.get(Prefs.junkTicks)["chrome-history"] == nil)
    }

    /// Safari and Firefox: no removal. Each installed one gets a row whose quiet button opens that browser.
    @Test func safariAndFirefoxOpenTheBrowserInstead() async throws {
        let t = TempHome()
        var s = try services(t)
        let opened = OpenedApps()
        s.appURL = { id in ["com.apple.Safari": URL(fileURLWithPath: "/Applications/Safari.app"),
                            "org.mozilla.firefox": URL(fileURLWithPath: "/Applications/Firefox.app")][id] }
        s.openURL = { opened.add($0) }
        let m = JunkModel(services: s)
        await m.scan()
        let rows = m.historyElsewhere
        #expect(rows.map(\.name) == ["Safari", "Firefox"])
        m.openBrowser(rows[1])
        #expect(opened.urls == [URL(fileURLWithPath: "/Applications/Firefox.app")])
        // Nothing of theirs is ever in a plan.
        #expect(m.plan()?.items.isEmpty != false)
    }
}

final class OpenedApps: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [URL] = []
    func add(_ u: URL) { lock.lock(); list.append(u); lock.unlock() }
    var urls: [URL] { lock.lock(); defer { lock.unlock() }; return list }
}
