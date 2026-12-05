// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation
import Testing

/// The source half of the budgets (`scripts/budgets.tsv`, `docs/PERFORMANCE.md` "Budgets"): no privileged part, no
/// login item outside its switch, no new prompt, no network use. `scripts/budgets.sh` checks the built app; this
/// fails `swift test` as soon as a source names a forbidden API.
@Suite struct BudgetsTests {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    struct Budgets {
        var limits: [String: Int] = [:]
        var forbidden: [(word: String, why: String)] = []
        var allowed: [String: String] = [:]
        var urls: Set<String> = []
        var marks: [String] = []
    }

    static func load() throws -> Budgets {
        let text = try String(contentsOf: repo.appendingPathComponent("scripts/budgets.tsv"), encoding: .utf8)
        var b = Budgets()
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) where !line.hasPrefix("#") {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            switch f[0] {
            case "limit": b.limits[f[1]] = Int(f[2])
            case "forbid-source": b.forbidden.append((f[1], f.count > 2 ? f[2] : ""))
            case "allow-source": b.allowed[f[1]] = f[2]
            case "allow-url": b.urls.insert(f[1])
            case "mark": b.marks.append(f[1])
            case "forbid-symbol", "forbid-framework", "forbid-string", "forbid-plist-key": break
            default: Issue.record("budgets.tsv: unknown entry \(f[0])")
            }
        }
        return b
    }

    /// Every file of `Sources/`, `App/` and `project.yml` under `root`, as (relative path, text).
    static func sources(under root: URL) -> [(String, String)] {
        var out: [(String, String)] = []
        for top in ["Sources", "App"] {
            let base = root.appendingPathComponent(top)
            guard let e = FileManager.default.enumerator(atPath: base.path) else { continue }
            while let rel = e.nextObject() as? String {
                let url = base.appendingPathComponent(rel)
                guard let t = try? String(contentsOf: url, encoding: .utf8) else { continue }
                out.append(("\(top)/\(rel)", t))
            }
        }
        if let t = try? String(contentsOf: root.appendingPathComponent("project.yml"), encoding: .utf8) {
            out.append(("project.yml", t))
        }
        return out
    }

    /// `word` as a whole word, as `grep -w` reads it: no letter, digit or underscore just before or after.
    static func containsWord(_ text: String, _ word: String) -> Bool {
        func isWord(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" }
        var from = text.startIndex
        while let r = text.range(of: word, range: from..<text.endIndex) {
            let before = r.lowerBound == text.startIndex ? nil : text[text.index(before: r.lowerBound)]
            let after = r.upperBound == text.endIndex ? nil : text[r.upperBound]
            let startOK = before.map { !isWord($0) } ?? true || !(word.first.map(isWord) ?? false)
            let endOK = after.map { !isWord($0) } ?? true || !(word.last.map(isWord) ?? false)
            if startOK && endOK { return true }
            from = r.upperBound
        }
        return false
    }

    /// What `root` breaks: forbidden words outside their one allowed file, and URLs in Swift files not listed.
    static func violations(under root: URL, budgets b: Budgets) -> [String] {
        var out: [String] = []
        let urlPattern = try! NSRegularExpression(pattern: #"https?://[A-Za-z0-9.-]+\.[A-Za-z]{2,}[^ "\\)]*"#)
        for (path, text) in sources(under: root) {
            for (word, why) in b.forbidden where containsWord(text, word) && b.allowed[word] != path {
                out.append("\(path) names \(word) (\(why))")
            }
            guard path.hasSuffix(".swift") else { continue }
            for m in urlPattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                let u = String(text[Range(m.range, in: text)!])
                if !b.urls.contains(u) { out.append("\(path) names the URL \(u)") }
            }
        }
        return out
    }

    @Test func theDataFileHasEveryLimit() throws {
        let b = try Self.load()
        for name in ["dmg-bytes", "app-bytes", "memory-map-mb", "first-map-frame-ms", "executables", "login-items",
                     "privileged-parts", "entitlements"] {
            #expect(b.limits[name] != nil, "budgets.tsv has no limit \(name)")
        }
        #expect(b.limits["privileged-parts"] == 0)
        #expect(b.limits["entitlements"] == 0)
        #expect((b.limits["login-items"] ?? 99) <= 1)
        #expect(b.marks.contains("did finish launching"))
    }

    @Test func noSourceNamesAForbiddenAPI() throws {
        let b = try Self.load()
        #expect(!b.forbidden.isEmpty)
        #expect(Self.sources(under: Self.repo).count > 50, "the sources were not found")
        let found = Self.violations(under: Self.repo, budgets: b)
        #expect(found.isEmpty, "\(found.joined(separator: "\n"))")
    }

    /// The check bites: planted words and a URL in a temporary tree are each found.
    @Test func aPlantedForbiddenAPIIsFound() throws {
        let b = try Self.load()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("oortclean-budgets-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = root.appendingPathComponent("Sources/Planted")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let planted: [String: String] = [
            "a.swift": "import ServiceManagement\nlet r = SMJobBless(nil, nil, nil, nil)\n",
            "b.swift": "try SMAppService.loginItem(identifier: \"x\").register()\n",
            "c.swift": "let s = \"do shell script \\\"x\\\" with administrator privileges\"\n",
            "d.swift": "let t = URLSession.shared\nlet u = URL(string: \"https://example.com/collect\")!\n",
            "e.swift": "UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }\n",
            "f.swift": "let pseudo = \"sudoku\"\n",
        ]
        for (name, text) in planted { try text.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        let found = Self.violations(under: root, budgets: b)
        for needle in ["names SMJobBless", "names SMAppService", "names with administrator privileges", "names URLSession",
                       "names the URL https://example.com/collect", "names UNUserNotificationCenter"] {
            #expect(found.contains { $0.contains(needle) }, "not found: \(needle)")
        }
        #expect(!found.contains { $0.hasPrefix("Sources/Planted/f.swift") }, "a word inside another word was flagged")
    }
}
