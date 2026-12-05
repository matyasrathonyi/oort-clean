// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation
import Testing

/// The source half of the budgets (`scripts/budgets.tsv`, `docs/PERFORMANCE.md` "Budgets"): no persistent privileged
/// part, elevation only in the one elevation file and with fixed commands, no login item outside its switch, no new
/// prompt, no network use. `scripts/budgets.sh` checks the built app; this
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
        var elevationFiles: [String] = []
        var elevation: [(word: String, why: String)] = []
        var neverInElevation: [(word: String, why: String)] = []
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
            case "elevation-file": b.elevationFiles.append(f[1])
            case "forbid-elevation": b.elevation.append((f[1], f.count > 2 ? f[2] : ""))
            case "forbid-in-elevation": b.neverInElevation.append((f[1], f.count > 2 ? f[2] : ""))
            case "forbid-symbol", "forbid-framework", "forbid-string", "forbid-plist-key", "allow-in", "forbid-agent": break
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
        if b.elevationFiles.count != 1 { out.append("budgets.tsv must name exactly one elevation-file") }
        let urlPattern = try! NSRegularExpression(pattern: #"https?://[A-Za-z0-9.-]+\.[A-Za-z]{2,}[^ "\\)]*"#)
        for (path, text) in sources(under: root) {
            for (word, why) in b.forbidden where containsWord(text, word) && b.allowed[word] != path {
                out.append("\(path) names \(word) (\(why))")
            }
            // Elevation only in the elevation file; there, fixed commands and nothing that installs.
            let isElevation = b.elevationFiles.first == path
            for (word, why) in b.elevation where !isElevation && containsWord(text, word) {
                out.append("\(path) names \(word) outside the elevation file (\(why))")
            }
            if isElevation {
                for (word, why) in b.neverInElevation where containsWord(text, word) { out.append("\(path) names \(word) (\(why))") }
                if text.contains("\\(") { out.append("\(path) builds a string from a value (string interpolation)") }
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
                     "privileged-parts", "entitlements", "agent-bytes", "agent-executables", "agent-memory-mb",
                     "agent-cpu-millipercent", "agent-wakeups-centi"] {
            #expect(b.limits[name] != nil, "budgets.tsv has no limit \(name)")
        }
        #expect(b.limits["privileged-parts"] == 0)
        #expect(b.limits["entitlements"] == 0)
        #expect((b.limits["login-items"] ?? 99) <= 1)
        // The menu bar part's budgets (docs/MENU-BAR.md): 15 MB, 0.05 % of one core, 0.5 wakeups a second.
        #expect((b.limits["agent-memory-mb"] ?? 99) <= 15)
        #expect((b.limits["agent-cpu-millipercent"] ?? 999) <= 50)
        #expect((b.limits["agent-wakeups-centi"] ?? 999) <= 50)
        // The login item API is named in one file, Settings' switch.
        #expect(b.allowed["SMAppService"] == "Sources/OortCleanUI/Model/MenuAgentControl.swift")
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

    /// Elevation: allowed in the named file with fixed commands; refused anywhere else, and refused there when it
    /// would install a persistent privileged part or build a command from a value. A launch daemon is refused anywhere.
    @Test func elevationIsAllowedOnlyInItsFileAndNeverPersists() throws {
        let b = try Self.load()
        let elevation = try #require(b.elevationFiles.first)
        #expect(b.elevationFiles == ["Sources/OortCleanCore/TuneUp/Elevation.swift"])
        #expect(b.elevation.contains { $0.word == "with administrator privileges" } && b.elevation.contains { $0.word == "AuthorizationCreate" })
        #expect(!b.forbidden.contains { $0.word == "osascript" || $0.word == "sudo" }, "an elevation word is also a plain forbid-source")
        func violations(_ files: [String: String]) throws -> [String] {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("oortclean-elevation-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            for (rel, text) in files {
                let url = root.appendingPathComponent(rel)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try text.write(to: url, atomically: true, encoding: .utf8)
            }
            return Self.violations(under: root, budgets: b)
        }
        let fixed = "let purge = \"do shell script \\\"/usr/sbin/purge\\\" with administrator privileges\"\nlet tool = \"/usr/bin/osascript\"\n"
        #expect(try violations([elevation: fixed]).isEmpty)
        let elsewhere = try violations(["Sources/OortCleanUI/Other.swift": fixed])
        #expect(elsewhere.contains { $0.contains("names with administrator privileges outside the elevation file") })
        #expect(elsewhere.contains { $0.contains("names osascript outside the elevation file") })
        let installs = try violations([elevation: fixed + "let d = \"do shell script \\\"/bin/launchctl bootstrap system /Library/LaunchDaemons/x.plist\\\" with administrator privileges\"\n"])
        #expect(installs.contains { $0.contains("names launchctl") } && installs.contains { $0.contains("names /Library/LaunchDaemons") })
        let built = try violations([elevation: fixed + "func run(_ p: String) -> String { \"do shell script \\\"rm -rf \\(p)\\\" with administrator privileges\" }\n"])
        #expect(built.contains { $0.contains("string interpolation") })
        let daemon = try violations([elevation: "let s = SMAppService.daemon(plistName: \"x.plist\")\n"])
        #expect(daemon.contains { $0.contains("names daemon(plistName") })
    }
}
