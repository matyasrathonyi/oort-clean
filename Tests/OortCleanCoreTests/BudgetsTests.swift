// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import CryptoKit
import Foundation
import Testing

/// The source half of the budgets (`scripts/budgets.tsv`, `docs/PERFORMANCE.md` "Budgets"): no persistent privileged
/// part, elevation only in the one pinned elevation file and with fixed commands, no login item outside its switch,
/// no new prompt, no network use. `scripts/budgets.sh` checks the built app; this fails `swift test` as soon as a
/// source names a forbidden API or the elevation file differs from its pin. A tripwire for mistakes and a forcing
/// function for review, not proof against deliberate evasion.
@Suite struct BudgetsTests {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    struct Budgets {
        var limits: [String: Int] = [:]
        var embeds: [String: String] = [:]
        var embedCommits: [String: String] = [:]
        var executables: [String] = []
        var plist: [String: String] = [:]
        var forbidden: [(word: String, why: String)] = []
        var allowed: [String: String] = [:]
        var urls: Set<String> = []
        var marks: [String] = []
        var elevationFiles: [(path: String, sha256: String)] = []
        var elevationLines: Int?
        var elevation: [(word: String, why: String)] = []
        var confined: [(word: String, folder: String, why: String)] = []
        var neverInElevation: [(word: String, why: String)] = []
        var neverInElevationCode: [(text: String, why: String)] = []
        var elevationAllows: [String] = []
        var symbols: [(entry: String, tag: String)] = []
        var strings: [(entry: String, tag: String)] = []
    }

    static func load() throws -> Budgets {
        let text = try String(contentsOf: repo.appendingPathComponent("scripts/budgets.tsv"), encoding: .utf8)
        var b = Budgets()
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) where !line.hasPrefix("#") {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            func at(_ i: Int) -> String { f.count > i ? f[i] : "" }
            switch f[0] {
            case "limit": b.limits[f[1]] = Int(f[2])
            case "forbid-source": b.forbidden.append((f[1], at(2)))
            case "allow-source": b.allowed[f[1]] = f[2]
            case "allow-url": b.urls.insert(f[1])
            case "mark": b.marks.append(f[1])
            case "elevation-file": b.elevationFiles.append((f[1], at(2)))
            case "elevation-lines": b.elevationLines = Int(f[1])
            case "forbid-elevation": b.elevation.append((f[1], at(2)))
            case "confine": b.confined.append((f[1], f[2], at(3)))
            case "forbid-in-elevation": b.neverInElevation.append((f[1], at(2)))
            case "forbid-in-elevation-code": b.neverInElevationCode.append((f[1], at(2)))
            case "allow-elevation": b.elevationAllows.append(f[1])
            case "forbid-symbol": b.symbols.append((f[1], at(2)))
            case "forbid-string": b.strings.append((f[1], at(2)))
            case "embed": b.embeds[f[1]] = at(2); b.embedCommits[f[1]] = at(3)
            case "allow-exec": b.executables.append(f[1])
            case "require-plist": b.plist[f[1]] = at(2)
            case "forbid-framework", "forbid-plist-key", "allow-in", "forbid-agent": break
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

    /// `word` as a whole word, as `grep -w` reads it: no letter, digit or underscore just before or after. A trailing
    /// `*` matches any word that starts with the rest (`Authorization*`), as scripts/budgets.sh reads it.
    static func containsWord(_ text: String, _ entry: String) -> Bool {
        let prefix = entry.hasSuffix("*")
        let word = prefix ? String(entry.dropLast()) : entry
        func isWord(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" }
        var from = text.startIndex
        while let r = text.range(of: word, range: from..<text.endIndex) {
            let before = r.lowerBound == text.startIndex ? nil : text[text.index(before: r.lowerBound)]
            let after = r.upperBound == text.endIndex ? nil : text[r.upperBound]
            let startOK = before.map { !isWord($0) } ?? true || !(word.first.map(isWord) ?? false)
            let endOK = prefix || after.map { !isWord($0) } ?? true || !(word.last.map(isWord) ?? false)
            if startOK && endOK { return true }
            from = r.upperBound
        }
        return false
    }

    /// Swift code without its comments and string literals, as `code_only` in scripts/budgets.sh reads it.
    static func codeOnly(_ text: String) -> String {
        var s = text
        for (p, with) in [(#"(#+)"[\s\S]*?"\1"#, "\"\""), (#""""[\s\S]*?""""#, "\"\""), (#""(?:\\.|[^"\\\n])*""#, "\"\""),
                          (#"/\*[\s\S]*?\*/"#, ""), (#"//[^\n]*"#, "")] {
            s = s.replacingOccurrences(of: p, with: with, options: .regularExpression)
        }
        return s
    }

    static func sha256(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The shape of each script line: a private constant, one raw literal, absolute tools under `env -i`.
    static let lineShape = try! NSRegularExpression(pattern:
        ##"^    private static let [A-Za-z]+Script = #"do shell script "/usr/bin/env -i [^"]*" with prompt "[^"]*" with administrator privileges"#$"##,
        options: [.anchorsMatchLines])

    /// What `root` breaks: forbidden words outside their one allowed file, the elevation file's pin and rules, and
    /// URLs in Swift files not listed.
    static func violations(under root: URL, budgets b: Budgets) -> [String] {
        var out: [String] = []
        if b.elevationFiles.count != 1 { out.append("budgets.tsv must name exactly one elevation-file") }
        let urlPattern = try! NSRegularExpression(pattern: #"https?://[A-Za-z0-9.-]+\.[A-Za-z]{2,}[^ "\\)]*"#)
        for (path, text) in sources(under: root) {
            for (word, why) in b.forbidden where containsWord(text, word) && b.allowed[word] != path {
                out.append("\(path) names \(word) (\(why))")
            }
            // Elevation only in the elevation file; its names only in its folder; there, the pin and fixed lines.
            let isElevation = b.elevationFiles.first?.path == path
            for (word, why) in b.elevation where !isElevation && containsWord(text, word) {
                out.append("\(path) names \(word) outside the elevation file (\(why))")
            }
            if path.hasSuffix(".swift") {
                let code = codeOnly(text)
                for c in b.confined where !path.hasPrefix(c.folder) && containsWord(code, c.word) {
                    out.append("\(path) names \(c.word) outside \(c.folder) (\(c.why))")
                }
            }
            if isElevation, let pin = b.elevationFiles.first?.sha256 {
                if sha256(text) != pin { out.append("\(path) changed: its SHA-256 is \(sha256(text)), budgets.tsv pins \(pin)") }
                for (word, why) in b.neverInElevation where containsWord(text, word) { out.append("\(path) names \(word) (\(why))") }
                if text.contains("\\") { out.append("\(path) has a backslash (string interpolation or an escape)") }
                let code = codeOnly(text)
                for (t, why) in b.neverInElevationCode where code.contains(t) { out.append("\(path) code has \(t) (\(why))") }
                let lines = text.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                let got = lines.map { $0.components(separatedBy: "do shell script").count - 1 }.reduce(0, +)
                let shaped = lineShape.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
                if got != b.elevationLines || shaped != b.elevationLines {
                    out.append("\(path) holds \(got) script lines, \(shaped) of the fixed shape; budgets.tsv allows \(b.elevationLines ?? -1)")
                }
            }
            guard path.hasSuffix(".swift") else { continue }
            for m in urlPattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                let u = String(text[Range(m.range, in: text)!])
                if !b.urls.contains(u) { out.append("\(path) names the URL \(u)") }
            }
        }
        return out
    }

    /// A temporary tree holding `files`, checked, then removed.
    static func violations(_ files: [String: String], budgets b: Budgets) throws -> [String] {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("oortclean-budgets-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for (rel, text) in files {
            let url = root.appendingPathComponent(rel)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        return violations(under: root, budgets: b)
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

    /// The updater (docs/RELEASE.md, "Updates"): Sparkle at the version project.yml pins, and the Info.plist values
    /// budgets.tsv requires written in project.yml, so a change to either is a change to both.
    @Test func theUpdaterIsPinnedAndItsSettingsAreTheBudgets() throws {
        let b = try Self.load()
        let yml = try String(contentsOf: Self.repo.appendingPathComponent("project.yml"), encoding: .utf8)
        let sparkle = try #require(b.embeds["Sparkle"], "budgets.tsv embeds no Sparkle")
        let commit = try #require(b.embedCommits["Sparkle"], "the embed line names no commit")
        #expect(commit.count == 40 && commit.allSatisfy(\.isHexDigit), "a full commit id: \(commit)")
        #expect(yml.contains("url: https://github.com/sparkle-project/Sparkle\n    revision: \(commit)\n"),
                "project.yml must pin Sparkle \(sparkle) at the commit \(commit)")
        #expect(yml.contains("the tag \(sparkle) pointed at"), "project.yml must say which version the commit is")
        #expect(b.embeds.count == 1, "one embedded framework: \(b.embeds.keys.sorted())")
        for (key, value) in b.plist {
            #expect(yml.contains("        \(key): \(value)\n"), "project.yml must set \(key): \(value)")
        }
        #expect(b.plist["SUEnableSystemProfiling"] == "false", "never the system profile")
        #expect(b.plist["SUFeedURL"] == "https://oortclean.com/appcast.xml")
        #expect(b.plist["SURequireSignedFeed"] == "true" && b.plist["SUVerifyUpdateBeforeExtraction"] == "true")
        #expect((b.limits["executables"] ?? 99) <= 4)
        #expect(b.executables.count == b.limits["executables"], "each allowed executable is named: \(b.executables)")
        // The feed the delegate returns is the Info.plist one, and the only feed the sources may name.
        let updater = try String(contentsOf: Self.repo.appendingPathComponent("App/Updater.swift"), encoding: .utf8)
        let feed = try #require(b.plist["SUFeedURL"])
        #expect(updater.contains("static let feed = \"\(feed)\""), "App/Updater.swift must return \(feed)")
        #expect(b.urls.contains(feed))
        #expect(updater.contains("clearFeedURLFromUserDefaults()") && updater.contains("sendsSystemProfile = false"),
                "the preferences must not override the feed or switch the system profile on")
        #expect((b.limits["dmg-bytes"] ?? 0) <= 3_500_000, "Sparkle fits the download with an LZMA DMG")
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
        let planted: [String: String] = [
            "Sources/Planted/a.swift": "import ServiceManagement\nlet r = SMJobBless(nil, nil, nil, nil)\n",
            "Sources/Planted/b.swift": "try SMAppService.loginItem(identifier: \"x\").register()\n",
            "Sources/Planted/c.swift": "let s = \"do shell script \\\"x\\\" with administrator privileges\"\n",
            "Sources/Planted/d.swift": "let t = URLSession.shared\nlet u = URL(string: \"https://example.com/collect\")!\n",
            "Sources/Planted/e.swift": "UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }\n",
            "Sources/Planted/f.swift": "let pseudo = \"sudoku\"\n",
        ]
        let found = try Self.violations(planted, budgets: b)
        for needle in ["names SMJobBless", "names SMAppService", "names administrator privileges outside", "names URLSession",
                       "names the URL https://example.com/collect", "names UNUserNotificationCenter"] {
            #expect(found.contains { $0.contains(needle) }, "not found: \(needle)")
        }
        #expect(!found.contains { $0.hasPrefix("Sources/Planted/f.swift") }, "a word inside another word was flagged")
    }

    /// The elevation file is pinned: budgets.tsv holds the SHA-256 of its text, and the real file matches it. A change
    /// to what runs as root is a change to that budget line.
    @Test func theElevationFileIsPinned() throws {
        let b = try Self.load()
        let e = try #require(b.elevationFiles.first)
        #expect(b.elevationFiles.count == 1 && e.path == "Sources/OortCleanCore/TuneUp/Elevation.swift")
        #expect(e.sha256.count == 64 && e.sha256.allSatisfy { $0.isHexDigit && !$0.isUppercase })
        let text = try String(contentsOf: Self.repo.appendingPathComponent(e.path), encoding: .utf8)
        #expect(Self.sha256(text) == e.sha256, "Elevation.swift changed: read the change, then pin its new SHA-256 in budgets.tsv")
        #expect(b.elevationLines == 3)
        // The same file with one harmless line more fails on the pin alone.
        let changed = try Self.violations([e.path: text + "// a harmless line\n"], budgets: b)
        #expect(changed.contains { $0.contains("changed: its SHA-256") })
        #expect(try Self.violations([e.path: text], budgets: b).isEmpty)
    }

    /// The app binary may hold only what the elevation file uses; every other elevation entry stays forbidden.
    @Test func theBinaryMayHoldOnlyWhatTheElevationFileUses() throws {
        let b = try Self.load()
        #expect(Set(b.elevationAllows) == ["_OBJC_CLASS_$_NSAppleScript", "_NSAppleScriptErrorNumber", "_NSAppleScriptErrorMessage",
                                           "with administrator privileges", "do shell script"])
        let tagged = Set((b.symbols + b.strings).filter { $0.tag == "elevation" }.map(\.entry))
        #expect(Set(b.elevationAllows).isSubset(of: tagged), "an allow-elevation line names no elevation entry")
        for e in ["osascript", "/usr/bin/sudo", "execute-with-privileges", "authopen", "_AuthorizationCreate",
                  "_AuthorizationExecuteWithPrivileges", "_OBJC_CLASS_$_OSAScript", "_dlopen"] {
            #expect(tagged.contains(e) && !b.elevationAllows.contains(e), "\(e)")
        }
    }

    /// Every bypass two hostile reviews planted is found, each by its own rule (scripts/budgets.sh's self-test plants
    /// the same). Each plant starts from the real, pinned elevation file.
    @Test func everyReviewedBypassIsFound() throws {
        let b = try Self.load()
        let elev = try #require(b.elevationFiles.first?.path)
        let real = try String(contentsOf: Self.repo.appendingPathComponent(elev), encoding: .utf8)
        func found(_ other: String?, elevation extra: String = "") throws -> [String] {
            var files = [elev: real + extra]
            if let other { files["Sources/OortCleanCore/Support/Extra.swift"] = other }
            return try Self.violations(files, budgets: b)
        }
        func expectFound(_ f: [String], _ needles: [String], _ what: Comment) {
            for n in needles { #expect(f.contains { $0.contains(n) }, "\(what): not found \(n)") }
        }
        // A second root path in another file, through the elevation file's names and the clause without "with".
        expectFound(try found("""
            public func extraRoot(runner: CommandRunner) throws -> CommandResult {
                try runner.run(executable: Elevation.tool, arguments: ["-e", #"do shell script "/usr/bin/true" administrator privileges true"#], environment: Elevation.environment)
            }
            """), ["names administrator privileges outside", "names Elevation* outside Sources/OortCleanCore/TuneUp/"], "the clause without with")
        expectFound(try found(##"let s = #"do shell script "/usr/bin/true" given «class badm»:true"#"##), ["names badm outside"], "the raw code")
        // macOS's other ways to the same dialog.
        expectFound(try found("""
            let a = ["/usr/bin/security", "execute-with-privileges", "/bin/sh", "-c", "true"]
            let b = ["/usr/libexec/authopen", "-c", "-w", "/etc/sudoers.d/x"]
            var r: AuthorizationRef?
            """), ["names execute-with-privileges outside", "names authopen outside", "names Authorization* outside"], "other ways")
        expectFound(try found("let s = NSAppleScript(source: \"x\")\nlet t = \"/usr/bin/osascript\"\nlet c = \"osacompile\"\n"),
                    ["names NSAppleScript outside", "names osascript outside", "names osacompile outside"], "script runners")
        // Strings built at run time, and lookups by name, in another file.
        expectFound(try found("""
            enum Planted {
                static let fn = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "Authorization" + "ExecuteWithPrivileges")
                static let runner = "/usr/bin/" + "osa" + "script"
                static let words = "with admin" + "istrator privileges"
            }
            """), ["names dlsym", "names Authorization* outside"], "built at run time")
        expectFound(try found("let h = dlopen(\"/x\", 0)\nlet c: AnyClass? = NSClassFromString(\"x\")\nlet s = NSSelectorFromString(\"x\")\n"),
                    ["names dlopen outside", "names NSClassFromString outside", "names NSSelectorFromString outside"], "lookups")
        // In the elevation file: a raw string's interpolation, a lasting root part, joined strings, a launch daemon.
        expectFound(try found(nil, elevation: ##"""
            extension Elevation {
                static func joined(_ path: String) -> String { #"do shell script "/usr/bin/env -i /bin/rm -rf \#(path)" with administrator privileges"# }
            }

            """##), ["has a backslash", "holds 4 script lines", "changed: its SHA-256"], "raw interpolation")
        expectFound(try found(nil, elevation: #"""
            extension Elevation {
                private static let keepScript = #"do shell script "/usr/bin/env -i /usr/bin/install -o root -m 4755 /Users/Shared/t /usr/local/bin/t && /usr/bin/env -i /usr/bin/defaults write /Library/Preferences/com.apple.loginwindow LoginHook /Users/Shared/h" with prompt "x" with administrator privileges"#
            }

            """#), ["names install", "names LoginHook", "names defaults", "names 4755", "holds 4 script lines, 4 of the fixed shape"], "setuid and hook")
        expectFound(try found(nil, elevation: """
            extension Elevation {
                static let dir = "/Library/Launch" + "Daemons"
                static let tool = "/bin/launch" + "ctl"
                static let args = ["boot" + "strap", "system"].joined(separator: " ")
            }

            """), ["code has +", "code has joined"], "joined in the elevation file")
        expectFound(try found(nil, elevation: ##"let load = #"do shell script "/bin/launchctl bootstrap system /Library/LaunchDaemons/x.plist" with administrator privileges"#"## + "\n"),
                    ["names launchctl", "names /Library/LaunchDaemons"], "launch daemon")
        expectFound(try found(nil, elevation: "let e = ProcessInfo.processInfo.environment\n"), ["code has Process", "code has environment"], "a value read")
        // A + or a word in a comment is not code, though it still changes the pin.
        let comment = try found(nil, elevation: "// a + b, joined\n")
        #expect(!comment.contains { $0.contains("code has") } && comment.contains { $0.contains("changed: its SHA-256") })
    }
}
