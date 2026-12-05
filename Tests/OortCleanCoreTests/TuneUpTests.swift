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
            if t.kind != .guide { #expect(t.sentence.contains("help") || t.sentence.contains("meant for"), "\(t.id.rawValue)") }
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

@Suite struct ElevationTests {
    /// The three scripts, exactly. Any change to what runs as root fails here first.
    @Test func theElevatedArgumentsAreExactConstants() {
        #expect(Elevation.tool == "/usr/bin/osascript")
        #expect(Elevation.environment == ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"])
        #expect(Elevation.arguments(.flushDNS) == ["-e", #"do shell script "/usr/bin/env -i /usr/bin/dscacheutil -flushcache && /usr/bin/env -i /usr/bin/killall -HUP mDNSResponder" with prompt "oort clean asks for an administrator to flush the DNS cache." with administrator privileges"#])
        #expect(Elevation.arguments(.emptyDiskCache) == ["-e", #"do shell script "/usr/bin/env -i /usr/sbin/purge" with prompt "oort clean asks for an administrator to empty the disk cache." with administrator privileges"#])
        #expect(Elevation.arguments(.rebuildSpotlight) == ["-e", #"do shell script "/usr/bin/env -i /usr/bin/mdutil -E /System/Volumes/Data" with prompt "oort clean asks for an administrator to rebuild the Spotlight index." with administrator privileges"#])
    }

    /// What each root line may hold: absolute tools under `env -i`, joined by `&&` only, no quote, no variable, no
    /// redirection, no subshell, nothing that installs.
    @Test func everyRootLineIsAbsoluteToolsUnderAnEmptyEnvironment() throws {
        for t in ElevatedTask.allCases {
            let s = Elevation.script(t)
            let line = try #require(s.split(separator: "\"").dropFirst().first.map(String.init))
            #expect(s.hasPrefix("do shell script \"") && s.hasSuffix(" with administrator privileges"))
            for bad in ["$", "`", "'", ";", "|", ">", "<", "(", ")", "*", "?", "~", "\\", "&&&"] { #expect(!line.contains(bad), "\(t) has \(bad)") }
            for part in line.components(separatedBy: " && ") {
                let words = part.split(separator: " ").map(String.init)
                #expect(words.count >= 3 && words[0] == "/usr/bin/env" && words[1] == "-i" && words[2].hasPrefix("/usr/"), "\(t): \(part)")
            }
        }
    }

    @Test func theRunnerIsCalledWithTheToolItsArgumentsItsEnvironmentAndATimeout() {
        let r = RecordingRunner()
        #expect(Elevation.run(.emptyDiskCache, runner: r) == .done)
        #expect(r.calls == [.init(executable: "/usr/bin/osascript", arguments: Elevation.arguments(.emptyDiskCache),
                                  environment: Elevation.environment, timeout: Elevation.timeout)])
    }

    @Test func cancelInTheDialogIsNotAFailure() {
        let r = RecordingRunner()
        r.answer = { _ in CommandResult(status: 1, stdout: "", stderr: "0:197: execution error: User canceled. (-128)\n") }
        #expect(Elevation.run(.flushDNS, runner: r) == .cancelled)
        r.answer = { _ in CommandResult(status: 1, stdout: "", stderr: "0:197: execution error: Unable to purge disk buffers: Operation not permitted (1)\n") }
        #expect(Elevation.run(.emptyDiskCache, runner: r) == .failed("Unable to purge disk buffers: Operation not permitted"))
        r.answer = { _ in CommandResult(status: 1, stdout: "", stderr: "") }
        #expect(Elevation.run(.emptyDiskCache, runner: r) == .failed("It ended before macOS answered."))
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

    @Test func anAdministratorTaskGoesThroughElevationOnly() {
        let r = RecordingRunner()
        #expect(TuneUpRunner(runner: r).run(.rebuildSpotlight) == .done(nil))
        #expect(r.calls.map(\.executable) == ["/usr/bin/osascript"])
        #expect(r.calls.first?.arguments == Elevation.arguments(.rebuildSpotlight))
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

    /// No task runs twice at once: a second start while one runs is refused and starts nothing.
    @Test func oneTaskAtATime() async {
        let r = RecordingRunner()
        let gate = DispatchSemaphore(value: 0)
        r.gate = gate
        let first = Task.detached { TuneUpRunner(runner: r).run(.emptyDiskCache) }
        while r.calls.isEmpty { await Task.yield() }
        let other = RecordingRunner()
        guard case .failed(let why) = TuneUpRunner(runner: other).run(.restartDock) else { Issue.record("a second task ran"); gate.signal(); return }
        #expect(why.contains("Another task"))
        #expect(other.calls.isEmpty)
        gate.signal()
        #expect(await first.value == .done(nil))
        #expect(TuneUpRunner(runner: other).run(.restartDock) == .done(nil))
    }
}
