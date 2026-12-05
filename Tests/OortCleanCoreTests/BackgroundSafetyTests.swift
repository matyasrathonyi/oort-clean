// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The background list's safety against what a hostile review found: a label shared with another job, a maker
// claimed from a name, links and `..` that lead into guarded places, and files too big to read. Temporary homes
// only; launchctl is never started (a scripted runner answers instead).

import Darwin
import Foundation
@testable import OortCleanCore
import Testing

/// launchctl as a test scripts it: `print` answers with `printStatus` and `printOut`, every other verb with 0.
final class ScriptedLaunchctl: CommandRunner, @unchecked Sendable {
    var calls: [[String]] = []
    var printStatus: Int32 = 113
    var printOut = ""
    func run(executable: String, arguments: [String], environment: [String: String]) throws -> CommandResult {
        calls.append(arguments)
        if arguments.first == "print" { return CommandResult(status: printStatus, stdout: printOut, stderr: "") }
        return CommandResult(status: 0, stdout: "", stderr: "")
    }
    func loadedFrom(_ plist: String) { printStatus = 0; printOut = "gui/501/x = {\n\tactive count = 0\n\tpath = \(plist)\n\ttype = LaunchAgent\n}\n" }
}

@Suite struct BackgroundSafetyTests {

    // MARK: 1. a label shared with another job

    /// An app moved its agent into its bundle with the same label and left the old plist behind, a user plist copies a
    /// vendor's label, and an own agent shares a label with a vendor agent. Each is marked; the leftovers are still
    /// offered for removal as files; the own agent is not offered "Turn off".
    @Test func aSharedLabelIsMarkedAndNeverTurnedOff() throws {
        let s = BackgroundSandbox()
        let app = s.apps.app("Example", id: "com.example.app")
        s.agent("Contents/Library/LaunchAgents/com.example.helper.plist", under: app,
                ["Label": "com.example.helper", "BundleProgram": "Contents/MacOS/Example", "RunAtLoad": true])
        let old = s.home + "/Library/LaunchAgents/com.example.helper.plist"
        s.agent("Library/LaunchAgents/com.example.helper.plist", ["Label": "com.example.helper", "Program": s.gone, "RunAtLoad": true])
        let tool = s.program("vendor-agent")
        s.agent("Library/LaunchAgents/com.vendor.agent.plist", under: s.system, ["Label": "com.vendor.agent", "Program": tool, "RunAtLoad": true])
        let copy = s.home + "/Library/LaunchAgents/zz-copy.plist"
        s.agent("Library/LaunchAgents/zz-copy.plist", ["Label": "com.vendor.agent", "Program": s.gone])
        let live = s.home + "/Library/LaunchAgents/live.plist"
        s.agent("Library/LaunchAgents/live.plist", ["Label": "com.vendor.agent", "Program": s.program("mine")])
        let alone = s.home + "/Library/LaunchAgents/alone.plist"
        s.agent("Library/LaunchAgents/alone.plist", ["Label": "com.example.alone", "Program": s.program("alone")])
        var r = s.reader()
        r.disabledLabels = []
        let rep = r.read()
        let byPath = Dictionary(uniqueKeysWithValues: rep.items.map { ($0.path, $0) })
        for p in [old, copy, live] { #expect(byPath[p]?.sameLabel == true, "\(p)") }
        #expect(byPath[alone]?.sameLabel == false)
        #expect(BackgroundOffer.offer(try #require(byPath[old])) == .remove)
        #expect(BackgroundOffer.offer(try #require(byPath[copy])) == .remove)
        #expect(BackgroundOffer.offer(try #require(byPath[live])) == .openLoginItems)
        #expect(BackgroundOffer.offer(try #require(byPath[alone])) == .turnOff)
    }

    /// The stop before a removal: launchctl acts only on the job that came from this very plist. Another job with the
    /// label keeps running and stays turned on, and only the file goes.
    @Test func launchdActsOnlyOnTheJobFromThisPlist() throws {
        let s = BackgroundSandbox()
        let la = s.home + "/Library/LaunchAgents"
        let path = la + "/com.example.helper.plist"
        s.agent("Library/LaunchAgents/com.example.helper.plist", ["Label": "com.example.helper", "Program": s.gone])
        let run = ScriptedLaunchctl()
        let c = BackgroundControl(home: s.home, uid: getuid(), runner: run)
        let t = "gui/\(getuid())/com.example.helper"
        // Another job holds the label: no bootout, no disable, no enable.
        run.loadedFrom("/Applications/Example.app/Contents/Library/LaunchAgents/com.example.helper.plist")
        try c.stop(path: path, label: "com.example.helper")
        #expect(throws: BackgroundControlError.otherJob) { try c.turnOff(path: path, label: "com.example.helper") }
        #expect(throws: BackgroundControlError.otherJob) { try c.turnOn(path: path, label: "com.example.helper") }
        #expect(run.calls == [["print", t], ["print", t], ["print", t]])
        // launchd's answer cannot be read: nothing changes.
        run.calls = []; run.printStatus = 1; run.printOut = ""
        #expect(throws: BackgroundControlError.self) { try c.stop(path: path, label: "com.example.helper") }
        #expect(throws: BackgroundControlError.self) { try c.turnOff(path: path, label: "com.example.helper") }
        run.printStatus = 0; run.printOut = "gui/501/x = {\n\ttype = LaunchAgent\n}\n"
        #expect(throws: BackgroundControlError.self) { try c.turnOn(path: path, label: "com.example.helper") }
        #expect(run.calls.allSatisfy { $0.first == "print" })
        // From this plist, named through a link on the way: stopped and turned off.
        run.calls = []
        symlink(s.home + "/Library", s.apps.tmp.path + "/alias")
        run.loadedFrom(s.apps.tmp.path + "/alias/LaunchAgents/com.example.helper.plist")
        try c.turnOff(path: path, label: "com.example.helper")
        #expect(run.calls == [["print", t], ["bootout", t], ["disable", t]])
        // Not loaded: nothing to stop; turning on and off still reach launchd's list.
        run.calls = []; run.printStatus = 113
        try c.stop(path: path, label: "com.example.helper")
        try c.turnOn(path: path, label: "com.example.helper")
        #expect(run.calls == [["print", t], ["print", t], ["enable", t]])
    }

    @Test func thePrintedPathIsTheTopLevelOne() {
        let out = "gui/501/a = {\n\tactive count = 0\n\tpath = /Users/me/Library/LaunchAgents/a.plist\n\tinherited environment = {\n\t\tpath = /elsewhere\n\t}\n}\n"
        #expect(BackgroundControl.parsePrintPath(out) == "/Users/me/Library/LaunchAgents/a.plist")
        #expect(BackgroundControl.parsePrintPath("gui/501/a = {\n\t\tpath = /nested\n}\n") == nil)
        #expect(BackgroundControl.parsePrintPath("\tpath = relative") == nil)
    }

    // MARK: 2. "Made by Apple" needs evidence

    /// A `com.apple` label, a link to a macOS shell and a copy of it make no claim. In the person's own folder such
    /// an item can be turned off; elsewhere it is left alone with the reason it really has.
    @Test func madeByAppleNeedsEvidenceNotAName() throws {
        let s = BackgroundSandbox()
        let prog = s.program("not-apple")
        s.agent("Library/LaunchAgents/com.apple.softwareupdate.helper.plist",
                ["Label": "com.apple.softwareupdate.helper", "Program": prog, "RunAtLoad": true])
        let link = s.apps.tmp.path + "/bin/updater"
        symlink("/bin/zsh", link)
        let copy = s.apps.tmp.path + "/bin/zsh-copy"
        try FileManager.default.copyItem(atPath: "/bin/zsh", toPath: copy)
        s.agent("Library/LaunchAgents/net.example.linked.plist", ["Label": "net.example.linked", "ProgramArguments": [link, "-c", "echo hi\u{7}"], "RunAtLoad": true])
        s.agent("Library/LaunchAgents/net.example.copied.plist", ["Label": "net.example.copied", "ProgramArguments": [copy, "-c", "echo hi"], "RunAtLoad": true])
        s.agent("Library/LaunchAgents/com.apple.vendor.plist", under: s.system, ["Label": "com.apple.vendor", "Program": prog])
        var r = s.reader()
        r.signer = { CodeSigner.read($0) }
        r.disabledLabels = []
        let rep = r.read()
        let by = Dictionary(uniqueKeysWithValues: rep.items.compactMap { i in i.label.map { ($0, i) } })
        let named = try #require(by["com.apple.softwareupdate.helper"])
        #expect(named.leaveAlone == nil)
        #expect(BackgroundOffer.offer(named) == .turnOff)
        for l in ["net.example.linked", "net.example.copied"] {
            let i = try #require(by[l])
            #expect(i.runsMacOSTool, "\(l)")
            #expect(i.signer == nil, "\(l)")
            #expect(i.leaveAlone == nil, "\(l)")
        }
        #expect(by["net.example.linked"]?.runs == "zsh -c echo hi")
        #expect(by["net.example.copied"]?.runs == "zsh-copy -c echo hi")
        #expect(by["com.apple.vendor"]?.leaveAlone == BackgroundReader.appleNameNote)
        #expect(rep.items.allSatisfy { $0.leaveAlone?.hasPrefix("Made by Apple") != true })
    }

    /// The signature is checked against Apple's root: Apple's own program is Apple's; an ad hoc signature names
    /// nobody.
    @Test func theSignatureIsCheckedNotJustRead() throws {
        #expect(CodeSigner.read("/usr/bin/true")?.apple == true)
        let t = TempDir()
        let copy = t.path + "/true-adhoc"
        try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: copy)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        p.arguments = ["-s", "-", "-f", copy]
        p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        #expect(p.terminationStatus == 0)
        #expect(CodeSigner.read(copy) == nil)
    }

    // MARK: 3. links and `..` never lead into a guarded place

    @Test func linksAndDotDotNeverLeadIntoAGuardedPlace() throws {
        let s = BackgroundSandbox()
        let docTool = s.apps.tmp.write("home/Documents/scripts/tool", bytes: 64)
        _ = s.apps.tmp.write("home/Library/Mobile Documents/com~apple~CloudDocs/tool", bytes: 64)
        _ = s.apps.tmp.mkdirs("home/bin")
        symlink(docTool, s.home + "/bin/tool")
        symlink(s.home + "/Library/Mobile Documents/com~apple~CloudDocs/tool", s.home + "/bin/cloud")
        s.agent("Library/LaunchAgents/a.plist", ["Label": "com.x.link", "Program": s.home + "/bin/tool"])
        s.agent("Library/LaunchAgents/b.plist", ["Label": "com.x.dots", "Program": s.home + "/bin/../Documents/scripts/tool"])
        s.agent("Library/LaunchAgents/c.plist", ["Label": "com.x.cloud", "ProgramArguments": [s.home + "/bin/cloud"]])
        // BundleProgram may not leave its app.
        let app = s.apps.app("Escape", id: "com.example.escape")
        s.agent("Contents/Library/LaunchAgents/e.plist", under: app, ["Label": "com.x.escape", "BundleProgram": "../../Documents/scripts/tool"])
        _ = s.program("outside")
        s.agent("Contents/Library/LaunchAgents/f.plist", under: app, ["Label": "com.x.outside", "BundleProgram": "../../../bin/outside"])
        // A linked Contents/Library (out of the app) and a login item that is a link are not read.
        let other = s.apps.app("Other", id: "com.example.other")
        s.agent("Library/LaunchAgents/hidden.plist", under: s.home + "/Documents", ["Label": "com.x.hidden", "Program": docTool])
        try FileManager.default.createDirectory(atPath: other + "/Contents", withIntermediateDirectories: true)
        symlink(s.home + "/Documents/Library", other + "/Contents/Library")
        let third = s.apps.app("Third", id: "com.example.third")
        _ = s.apps.tmp.mkdirs("home/Documents/Login.app/Contents")
        try FileManager.default.createDirectory(atPath: third + "/Contents/Library/LoginItems", withIntermediateDirectories: true)
        symlink(s.home + "/Documents/Login.app", third + "/Contents/Library/LoginItems/Login.app")
        let seen = Seen()
        var r = s.reader()
        r.signer = { p in seen.add(p); return nil }
        let rep = r.read()
        let state = Dictionary(uniqueKeysWithValues: rep.items.compactMap { i in i.label.map { ($0, i.programState) } })
        #expect(state["com.x.link"] == .notRead)
        #expect(state["com.x.dots"] == .notRead)
        #expect(state["com.x.cloud"] == .notRead)
        #expect(state["com.x.escape"] == .notRead)
        #expect(state["com.x.outside"] == .notChecked)
        #expect(state["com.x.hidden"] == nil)
        #expect(!rep.items.contains { $0.kind == .appLoginItem && $0.appName == "Third" })
        #expect(seen.paths.allSatisfy { !$0.contains("/Documents") && !$0.contains("Mobile Documents") && !$0.hasSuffix("/bin/tool") }, "\(seen.paths)")
        #expect(rep.leftovers.isEmpty)
        // A program in a guarded place is never called gone.
        #expect(BackgroundReader.programState(s.home + "/bin/../Documents/none", home: s.home) == .notRead)
    }

    /// A linked `~/Library/LaunchAgents` that leads into a guarded place is not read.
    @Test func aLinkedLaunchAgentsFolderIntoAGuardedPlaceIsNotRead() {
        let s = BackgroundSandbox()
        s.agent("Library/LaunchAgents/x.plist", under: s.home + "/Documents", ["Label": "com.x.inside", "Program": s.gone])
        _ = s.apps.tmp.mkdirs("home/Library")
        symlink(s.home + "/Documents/Library/LaunchAgents", s.home + "/Library/LaunchAgents")
        #expect(s.reader().read().items.isEmpty)
    }

    @Test func theResolverStopsAtGuardedPlacesAndLinkLoops() {
        let t = TempDir()
        let home = t.mkdirs("home")
        _ = t.mkdirs("home/Documents")
        symlink(home + "/loop-b", home + "/loop-a")
        symlink(home + "/loop-a", home + "/loop-b")
        symlink("Documents", home + "/rel")
        #expect(SafePath.resolve(home + "/loop-a", home: home) == .unreadable)
        #expect(SafePath.resolve(home + "/rel/x", home: home) == .guarded)
        #expect(SafePath.resolve(home + "/nothing/x", home: home) == .missing)
        #expect(SafePath.resolve("/Volumes/Backup/x", home: home) == .otherVolume)
        #expect(SafePath.resolve("relative", home: home) == .unreadable)
        if case .real = SafePath.resolve("/usr/bin/true", home: home) {} else { Issue.record("a plain path did not resolve") }
    }

    // MARK: 5. unbounded reads

    @Test func aHugePlistAFifoAndALinkAreNotRead() throws {
        let s = BackgroundSandbox()
        let la = s.home + "/Library/LaunchAgents"
        try FileManager.default.createDirectory(atPath: la, withIntermediateDirectories: true)
        let fd = open(la + "/huge.plist", O_CREAT | O_WRONLY, 0o644); ftruncate(fd, 512 * 1024 * 1024); close(fd)
        var before = rusage(); getrusage(RUSAGE_SELF, &before)
        #expect(LaunchAgentFacts.read(la + "/huge.plist") == nil)
        #expect(s.reader().read().items.isEmpty)
        var after = rusage(); getrusage(RUSAGE_SELF, &after)
        #expect(after.ru_maxrss - before.ru_maxrss < 64 << 20, "peak memory grew by \(after.ru_maxrss - before.ru_maxrss) bytes")
        #expect(mkfifo(la + "/fifo.plist", 0o600) == 0)
        #expect(SmallFile.read(la + "/fifo.plist", max: 10) == nil)
        s.agent("Library/LaunchAgents/real.plist", ["Label": "com.x.real", "Program": s.gone])
        symlink(la + "/real.plist", la + "/link.plist")
        #expect(SmallFile.read(la + "/link.plist", max: SmallFile.plistMax) == nil)
        #expect(LaunchAgentFacts.read(la + "/real.plist")?.label == "com.x.real")
        #expect(SmallFile.read(la + "/real.plist", max: 10) == nil)
    }

    @Test func aFolderIsReadUpToItsCap() throws {
        let t = TempDir()
        let d = t.mkdirs("many")
        for n in 0..<(BackgroundReader.maxEntries + 5) { _ = FileManager.default.createFile(atPath: d + "/\(n).plist", contents: Data()) }
        #expect(BackgroundReader.children(d).count == BackgroundReader.maxEntries)
    }

    // MARK: 7. text for agents

    @Test func shownTextIsCutAndHasNoControlCharacters() {
        let s = BackgroundReader.shown("a\u{1b}[31mb\nc" + String(repeating: "x", count: 5000))
        #expect(s.count == BackgroundItem.maxText)
        #expect(!s.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) })
        #expect(s.hasPrefix("a[31mbc"))
    }
}

final class Seen: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [String] = []
    func add(_ p: String) { lock.lock(); list.append(p); lock.unlock() }
    var paths: [String] { lock.lock(); defer { lock.unlock() }; return list }
}
