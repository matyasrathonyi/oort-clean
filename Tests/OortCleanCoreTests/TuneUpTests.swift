// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// Tune up: maintenance.json loads fail closed and names words only; the tasks are a closed enum whose tools and
// arguments are exact; the elevated scripts are constants; outcomes read right; one task at a time. No test starts a
// real tool: every runner here is a fake.

import Foundation
@testable import OortCleanCore
import Testing

/// Records every call and answers as told. Starts nothing.
final class RecordingRunner: CommandRunner, @unchecked Sendable {
    struct Call: Equatable { var executable: String; var arguments: [String]; var environment: [String: String]; var timeout: TimeInterval? }
    private let lock = NSLock()
    private(set) var calls: [Call] = []
    var answer: (Call) -> CommandResult = { _ in CommandResult(status: 0, stdout: "", stderr: "") }
    var gate: DispatchSemaphore?

    func run(executable: String, arguments: [String], environment: [String: String]) throws -> CommandResult {
        try run(executable: executable, arguments: arguments, environment: environment, timeout: nil)
    }

    func run(executable: String, arguments: [String], environment: [String: String], timeout: TimeInterval?) throws -> CommandResult {
        let c = Call(executable: executable, arguments: arguments, environment: environment, timeout: timeout)
        lock.lock(); calls.append(c); lock.unlock()
        gate?.wait()
        return answer(c)
    }
}

@Suite struct MaintenanceFileTests {
    static func bundled() throws -> [String: Any] {
        let d = try Data(contentsOf: try #require(MaintenanceLoader.bundledURL()))
        return try #require(try JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    static func load(_ o: [String: Any]) throws -> MaintenanceList {
        try MaintenanceLoader.load(data: try JSONSerialization.data(withJSONObject: o))
    }

    static func changingTask(_ id: String, _ change: (inout [String: Any]) -> Void) throws -> [String: Any] {
        var o = try bundled()
        var tasks = o["tasks"] as! [[String: Any]]
        let i = try #require(tasks.firstIndex { $0["id"] as? String == id })
        change(&tasks[i])
        o["tasks"] = tasks
        return o
    }

    @Test func theBundledFileLoadsWithEveryTaskOnce() throws {
        let l = try MaintenanceLoader.loadBundled()
        #expect(l.tasks.count == TuneUpTask.allCases.count)
        #expect(Set(l.tasks.map(\.id)) == Set(TuneUpTask.allCases))
        #expect(l.entries(.plain).map(\.id) == [.restartFinder, .restartDock, .resetQuickLook, .clearFontCaches, .verifyDisk])
        #expect(l.entries(.administrator).map(\.id) == [.flushDNS, .emptyDiskCache, .rebuildSpotlight])
        #expect(l.entries(.guide).map(\.id) == [.openDiskUtility, .openSpotlightSettings, .openLoginItems])
    }

    /// The file can never carry a command: any key beyond the words fails the whole file.
    @Test func aTaskThatNamesACommandFailsTheWholeFile() throws {
        for key in ["command", "executable", "arguments", "script", "path", "kind", "admin"] {
            let o = try Self.changingTask("flush-dns") { $0[key] = key == "arguments" ? ["-rf", "/"] : "/bin/rm" }
            #expect(throws: RuleLoadError.self) { try Self.load(o) }
        }
        var top = try Self.bundled()
        top["commands"] = ["/bin/sh"]
        #expect(throws: RuleLoadError.self) { try Self.load(top) }
    }

    @Test func anUnknownMissingOrRepeatedTaskFails() throws {
        var o = try Self.bundled()
        var tasks = o["tasks"] as! [[String: Any]]
        tasks.append(["id": "repair-permissions", "title": "x", "sentence": "x.", "button": "Run", "done": "x"])
        o["tasks"] = tasks
        #expect(throws: RuleLoadError.self) { try Self.load(o) }

        o = try Self.bundled()
        o["tasks"] = (o["tasks"] as! [[String: Any]]).filter { $0["id"] as? String != "verify-disk" }
        #expect(throws: RuleLoadError.self) { try Self.load(o) }

        o = try Self.bundled()
        let t = o["tasks"] as! [[String: Any]]
        o["tasks"] = t + [t[0]]
        #expect(throws: RuleLoadError.self) { try Self.load(o) }

        o = try Self.bundled()
        o["schemaVersion"] = 2
        #expect(throws: RuleLoadError.self) { try Self.load(o) }
        #expect(throws: RuleLoadError.self) { try MaintenanceLoader.load(data: Data("{".utf8)) }
        #expect(throws: RuleLoadError.self) { try MaintenanceLoader.load(data: Data("[]".utf8)) }
    }

    /// The lead's wording rule: no speed promise. And the HIG's: a button that opens a dialog ends with an ellipsis.
    @Test func wordsThatPromiseSpeedOrHideThePasswordFail() throws {
        for bad in ["Optimises your Mac.", "Boosts memory.", "Speeds up your Mac.", "Speed up Spotlight."] {
            let o = try Self.changingTask("restart-dock") { $0["sentence"] = bad }
            #expect(throws: RuleLoadError.self) { try Self.load(o) }
        }
        #expect(throws: RuleLoadError.self) { try Self.load(try Self.changingTask("flush-dns") { $0["button"] = "Flush" }) }
        #expect(throws: RuleLoadError.self) { try Self.load(try Self.changingTask("restart-dock") { $0["button"] = "Restart\u{2026}" }) }
        #expect(throws: RuleLoadError.self) { try Self.load(try Self.changingTask("restart-dock") { $0["done"] = nil }) }
        #expect(throws: RuleLoadError.self) { try Self.load(try Self.changingTask("open-login-items") { $0["done"] = "Opened." }) }
        #expect(throws: RuleLoadError.self) { try Self.load(try Self.changingTask("restart-dock") { $0["sentence"] = "Two\nlines." }) }
        #expect(throws: RuleLoadError.self) { try Self.load(try Self.changingTask("restart-dock") { $0["sentence"] = "" }) }
    }

    @Test func everyShippedSentenceSaysWhenItHelpsAndEndsInAFullStop() throws {
        for t in try MaintenanceLoader.loadBundled().tasks {
            #expect(t.sentence.hasSuffix("."))
            #expect(!t.sentence.contains("\u{2014}"))
            if t.kind != .guide { #expect(t.sentence.lowercased().contains("help") || t.sentence.lowercased().contains("meant for"), "\(t.id.rawValue)") }
        }
    }
}

@Suite struct TuneUpTaskTests {
    @Test func theKindsSplitTheTasksAndEachKindHasExactlyItsOwnAction() {
        for t in TuneUpTask.allCases {
            switch t.kind {
            case .plain: #expect(!t.commands.isEmpty && t.elevated == nil && t.guide == nil, "\(t)")
            case .administrator: #expect(t.commands.isEmpty && t.elevated != nil && t.guide == nil, "\(t)")
            case .guide: #expect(t.commands.isEmpty && t.elevated == nil && t.guide != nil, "\(t)")
            }
        }
        #expect(TuneUpTask.allCases.count == 11)
        #expect(ElevatedTask.allCases == [.flushDNS, .emptyDiskCache, .rebuildSpotlight])
        #expect(Set(TuneUpTask.allCases.compactMap(\.elevated)) == Set(ElevatedTask.allCases))
    }

    /// The exact tools and arguments: a change here is a change a reviewer must see.
    @Test func thePlainToolsAndArgumentsAreExact() {
        #expect(TuneUpTask.restartFinder.commands == [FixedCommand(executable: "/usr/bin/killall", arguments: ["Finder"])])
        #expect(TuneUpTask.restartDock.commands == [FixedCommand(executable: "/usr/bin/killall", arguments: ["Dock"])])
        #expect(TuneUpTask.resetQuickLook.commands == [FixedCommand(executable: "/usr/bin/qlmanage", arguments: ["-r"])])
        #expect(TuneUpTask.clearFontCaches.commands == [FixedCommand(executable: "/usr/bin/atsutil", arguments: ["databases", "-removeUser"])])
        #expect(TuneUpTask.verifyDisk.commands == [
            FixedCommand(executable: "/usr/sbin/diskutil", arguments: ["verifyVolume", "/"]),
            FixedCommand(executable: "/usr/sbin/diskutil", arguments: ["verifyVolume", "/System/Volumes/Data"]),
        ])
        // Read only: diskutil may only verify, never repair or erase.
        for c in TuneUpTask.allCases.flatMap(\.commands) where c.executable.hasSuffix("diskutil") { #expect(c.arguments.first == "verifyVolume") }
    }

    @Test func theGuidesOpenMacOSsOwnPlaces() {
        #expect(TuneUpTask.openDiskUtility.guide == URL(fileURLWithPath: "/System/Applications/Utilities/Disk Utility.app"))
        #expect(TuneUpTask.openSpotlightSettings.guide?.absoluteString == "x-apple.systempreferences:com.apple.Spotlight-Settings.extension")
        #expect(TuneUpTask.openLoginItems.guide?.absoluteString == "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")
    }
}

/// Records every ask and answers as told. Never asks macOS.
final class RecordingAsker: ElevationAsking, @unchecked Sendable {
    private let lock = NSLock()
    private var _asked: [ElevatedTask] = []
    var asked: [ElevatedTask] { lock.lock(); defer { lock.unlock() }; return _asked }
    var answer = ElevationAnswer(errorNumber: nil, message: "")
    var gate: DispatchSemaphore?
    func ask(_ t: ElevatedTask) -> ElevationAnswer {
        lock.lock(); _asked.append(t); lock.unlock()
        gate?.wait()
        return answer
    }
}

@Suite struct ElevationTests {
    static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Sources/OortCleanCore/TuneUp/Elevation.swift")
    static func source() throws -> String { try String(contentsOf: file, encoding: .utf8) }

    /// The three scripts, exactly, read from the file itself: they are private to it, so no other code can reach them.
    /// Any change to what runs as root fails here and on the file's pin (BudgetsTests).
    @Test func theElevatedScriptsAreExactConstants() throws {
        let lines = try Self.source().split(separator: "\n").map(String.init).filter { $0.contains("do shell script") && !$0.hasPrefix("//") }
        #expect(lines == [
            ##"    private static let flushDNSScript = #"do shell script "/usr/bin/env -i /usr/bin/dscacheutil -flushcache && /usr/bin/env -i /usr/bin/killall -HUP mDNSResponder" with prompt "oort clean asks for an administrator to flush the DNS cache." with administrator privileges"#"##,
            ##"    private static let emptyDiskCacheScript = #"do shell script "/usr/bin/env -i /usr/sbin/purge" with prompt "oort clean asks for an administrator to empty the disk cache." with administrator privileges"#"##,
            ##"    private static let rebuildSpotlightScript = #"do shell script "/usr/bin/env -i /usr/bin/mdutil -E /System/Volumes/Data" with prompt "oort clean asks for an administrator to rebuild the Spotlight index." with administrator privileges"#"##,
        ])
    }

    /// What each root line may hold: absolute tools under `env -i`, joined by `&&` only, no quote, no variable, no
    /// redirection, no subshell, nothing that installs.
    @Test func everyRootLineIsAbsoluteToolsUnderAnEmptyEnvironment() throws {
        let lines = try Self.source().split(separator: "\n").filter { $0.contains("do shell script") && !$0.hasPrefix("//") }
        #expect(lines.count == 3)
        for s in lines {
            let after = try #require(s.range(of: "do shell script \"")).upperBound
            let line = String(s[after...].prefix { $0 != "\"" })
            for bad in ["$", "`", "'", ";", "|", ">", "<", "(", ")", "*", "?", "~", "\\", "&&&"] { #expect(!line.contains(bad), "\(s) has \(bad)") }
            for part in line.components(separatedBy: " && ") {
                let words = part.split(separator: " ").map(String.init)
                #expect(words.count >= 3 && words[0] == "/usr/bin/env" && words[1] == "-i" && words[2].hasPrefix("/usr/"), "\(part)")
            }
        }
    }

    /// Who can reach what. The compiler enforces these access levels; this checks they are still the ones written.
    @Test func theScriptsAndTheWayToThemArePrivate() throws {
        let s = try Self.source()
        #expect(s.contains("\nenum Elevation {"), "Elevation must stay internal: no other module may name it")
        #expect(!s.contains("public enum Elevation") && !s.contains("public static") && !s.contains("public func"))
        for name in ["flushDNSScript", "emptyDiskCacheScript", "rebuildSpotlightScript"] {
            #expect(s.contains("    private static let \(name) = "), "\(name) is not private")
        }
        for decl in ["private static func script(_ t: ElevatedTask) -> String", "private static func execute(_ source: String)",
                     "private struct LiveAsker: ElevationAsking", "private static let serial"] {
            #expect(s.contains(decl), "not private: \(decl)")
        }
        // The only public names are the task enum and its cases; nothing else of this file leaves the module.
        let publics = s.split(separator: "\n").filter { $0.contains("public ") && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
        #expect(publics == ["public enum ElevatedTask: String, CaseIterable, Sendable {"])
        // Only one place in the sources holds NSAppleScript, and no test reaches the live asker.
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let e = FileManager.default.enumerator(atPath: tests.path)
        while let rel = e?.nextObject() as? String {
            guard rel.hasSuffix(".swift") else { continue }
            let t = try String(contentsOf: tests.appendingPathComponent(rel), encoding: .utf8)
            #expect(!t.contains("Elevation" + ".live"), "\(rel) reaches the live asker")
        }
    }

    /// A test process never asks, even through a runner built without an asker.
    @Test func aTestProcessNeverAsks() {
        #expect(RealHomeGuard.isTestProcess)
        #expect(TuneUpRunner().asker is NeverAsks)
    }

    @Test func theAskerIsCalledWithTheTaskOnly() async {
        let a = RecordingAsker()
        let out = await Task.detached { Elevation.run(.emptyDiskCache, asker: a) }.value
        #expect(out == .done)
        #expect(a.asked == [.emptyDiskCache])
    }

    /// On the main thread nothing is asked: the dialog would freeze the window.
    @Test @MainActor func neverOnTheMainThread() {
        let a = RecordingAsker()
        guard case .failed = Elevation.run(.flushDNS, asker: a) else { Issue.record("it ran on the main thread"); return }
        #expect(a.asked.isEmpty)
    }

    @Test func dontAllowInTheDialogIsNotAFailure() async {
        let a = RecordingAsker()
        func run(_ n: Int?, _ m: String) async -> ElevationOutcome {
            a.answer = ElevationAnswer(errorNumber: n, message: m)
            return await Task.detached { Elevation.run(.flushDNS, asker: a) }.value
        }
        #expect(await run(-128, "User canceled.") == .cancelled)
        #expect(await run(1, "Unable to purge disk buffers: Operation not permitted") == .failed("Unable to purge disk buffers: Operation not permitted"))
        #expect(await run(1, "") == .failed("It ended before macOS answered."))
        #expect(await run(nil, "") == .done)
    }

    /// A root tool's words reach the row as one plain line: no control or format character, at most 300 characters.
    @Test func aRootToolsWordsAreOnePlainLine() {
        #expect(Elevation.plainWords("line one\nline two\r\n\tend") == "line one line two end")
        #expect(Elevation.plainWords("red \u{1B}[31mtext\u{1B}[0m") == "red [31mtext [0m")
        #expect(Elevation.plainWords("abc\u{202E}fed\u{200B}x\u{0}y\u{7F}z") == "abc fed x y z")
        #expect(Elevation.plainWords("a\u{2028}b\u{2029}c\u{85}d") == "a b c d")
        #expect(Elevation.plainWords(" \n\t ") == "It ended before macOS answered.")
        #expect(Elevation.plainWords(String(repeating: "x", count: 500)).count == 300)
        #expect(Elevation.plainWords("Unable to purge disk buffers: Operation not permitted") == "Unable to purge disk buffers: Operation not permitted")
    }
}

@Suite(.serialized) struct TuneUpRunnerTests {
    @Test func aPlainTaskRunsItsFixedToolsWithAnEnvironmentSetWhole() {
        let r = RecordingRunner()
        #expect(TuneUpRunner(runner: r).run(.verifyDisk) == .done(nil))
        #expect(r.calls.map(\.executable) == ["/usr/sbin/diskutil", "/usr/sbin/diskutil"])
        #expect(r.calls.map(\.arguments) == [["verifyVolume", "/"], ["verifyVolume", "/System/Volumes/Data"]])
        #expect(r.calls.allSatisfy { $0.environment == ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"] && $0.timeout == 1800 })
    }

    /// An administrator task asks through Elevation only, in this process: no tool is started for it.
    @Test func anAdministratorTaskGoesThroughElevationOnly() async {
        let r = RecordingRunner(), a = RecordingAsker()
        var runner = TuneUpRunner(runner: r)
        runner.asker = a
        let tuneUp = runner
        #expect(await Task.detached { tuneUp.run(.rebuildSpotlight) }.value == .done(nil))
        #expect(a.asked == [.rebuildSpotlight])
        #expect(r.calls.isEmpty)
        a.answer = ElevationAnswer(errorNumber: -128, message: "User canceled.")
        #expect(await Task.detached { tuneUp.run(.flushDNS) }.value == .cancelled)
    }

    @Test func aGuideRunsNothing() {
        let r = RecordingRunner()
        guard case .failed = TuneUpRunner(runner: r).run(.openLoginItems) else { Issue.record("a guide ran"); return }
        #expect(r.calls.isEmpty)
    }

    @Test func failuresAreThePlainWordsOfTheTool() {
        let r = RecordingRunner()
        r.answer = { _ in CommandResult(status: 1, stdout: "", stderr: "No matching processes belonging to you were found\n") }
        #expect(TuneUpRunner(runner: r).run(.restartFinder) == .failed("The Finder was not running."))
        r.answer = { c in c.arguments.last == "/" ? CommandResult(status: 0, stdout: "The volume appears to be OK\n", stderr: "")
            : CommandResult(status: 1, stdout: "error: directory valence check failed\n", stderr: "") }
        guard case .failed(let why) = TuneUpRunner(runner: r).run(.verifyDisk) else { Issue.record("not a failure"); return }
        #expect(why.contains("directory valence") && why.contains("First Aid"))
    }

    /// A tile never shows a tool's own output: an administrator task's failure and an unknown exit are plain words.
    @Test func aFailureOnTheTileIsPlainWordsNeverTheToolsOutput() async {
        let a = RecordingAsker()
        a.answer = ElevationAnswer(errorNumber: 1, message: "Unable to purge disk buffers: Operation not permitted")
        var held = TuneUpRunner(runner: RecordingRunner())
        held.asker = a
        let tuneUp = held
        #expect(await Task.detached { tuneUp.run(.emptyDiskCache) }.value == .failed("The disk cache was not emptied. Nothing was changed."))
        #expect(await Task.detached { tuneUp.run(.flushDNS) }.value == .failed("It did not finish."))
        let r = RecordingRunner()
        r.answer = { _ in CommandResult(status: 3, stdout: "", stderr: "qlmanage: internal error 0x1f\n") }
        guard case .failed(let why) = TuneUpRunner(runner: r).run(.resetQuickLook) else { Issue.record("not a failure"); return }
        #expect(why == "It did not finish.")
        #expect(!why.contains("qlmanage") && !why.contains("code"))
    }

    /// No task runs twice at once: a second start while one runs is refused and starts nothing.
    @Test func oneTaskAtATime() async {
        let a = RecordingAsker()
        let gate = DispatchSemaphore(value: 0)
        a.gate = gate
        var held = TuneUpRunner(runner: RecordingRunner())
        held.asker = a
        let tuneUp = held
        let first = Task.detached { tuneUp.run(.emptyDiskCache) }
        while a.asked.isEmpty { await Task.yield() }
        let other = RecordingRunner()
        guard case .failed(let why) = TuneUpRunner(runner: other).run(.restartDock) else { Issue.record("a second task ran"); gate.signal(); return }
        #expect(why.contains("Another task"))
        #expect(other.calls.isEmpty)
        gate.signal()
        #expect(await first.value == .done(nil))
        #expect(TuneUpRunner(runner: other).run(.restartDock) == .done(nil))
    }
}
