// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The git check of project folders (`GitIgnoreCheck`) runs no program a repository names. Each test builds a
// repository in a temporary folder with one hostile setting whose program would make a marker file, asks the check,
// and proves the marker never appears. Needs the developer tools' git; without it the tests that run git are skipped
// (and the app then offers no project folder at all).

import Darwin
import Foundation
import Testing
@testable import OortCleanCore

@Suite struct GitCheckTests {
    static let real = GitIgnoreCheck(runner: ProcessCommandRunner())
    static let git = real.git()

    /// A repository in a temporary folder whose `.gitignore` ignores `node_modules`, with that folder in it.
    final class Repo {
        let tmp = TempDir()
        let repo: String
        let marker: String
        init(git: String) {
            repo = tmp.mkdirs("repo")
            marker = tmp.path + "/MARKER"
            tmp.mkdirs("repo/node_modules")
            tmp.write("repo/.gitignore", bytes: 0)
            try! "node_modules\n".write(toFile: repo + "/.gitignore", atomically: true, encoding: .utf8)
            tmp.write("repo/a.txt")
            Self.run(git, ["init", "-q", repo])
            Self.run(git, ["-C", repo, "add", "a.txt"])
        }
        /// Sets a value in the repository's own configuration.
        func config(_ key: String, _ value: String, git: String) { Self.run(git, ["-C", repo, "config", key, value]) }
        /// A shell command that makes the marker.
        var touch: String { "touch '\(marker)'; echo" }
        var markerExists: Bool { lstatItem(marker) != nil }
        static func run(_ git: String, _ args: [String]) {
            let env = ["PATH": "/usr/bin:/bin", "HOME": "/var/empty", "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null"]
            let r = try! ProcessCommandRunner().run(executable: git, arguments: args, environment: env, timeout: 30)
            precondition(r.status == 0, "git \(args) failed: \(r.stderr)")
        }
    }

    @Test(.enabled(if: git != nil)) func ignoredFolderIsSeenAsIgnored() {
        let r = Repo(git: Self.git!)
        #expect(Self.real.isIgnored(git: Self.git!, dir: r.repo, name: "node_modules"))
        #expect(!Self.real.isIgnored(git: Self.git!, dir: r.repo, name: "a.txt"))
    }

    /// The review's repro: git check-ignore ran a repository's core.fsmonitor command.
    @Test(.enabled(if: git != nil)) func fsmonitorNeverRuns() {
        let r = Repo(git: Self.git!)
        r.config("core.fsmonitor", r.touch, git: Self.git!)
        #expect(Self.real.isIgnored(git: Self.git!, dir: r.repo, name: "node_modules"))
        #expect(!r.markerExists)
    }

    @Test(.enabled(if: git != nil)) func everyHostileSettingStaysQuiet() throws {
        let git = Self.git!
        let settings: [(String, (Repo) -> String)] = [
            ("core.fsmonitor", { $0.touch }),
            ("core.hooksPath", { r in
                let hooks = r.tmp.mkdirs("hooks")
                for h in ["pre-commit", "post-checkout", "post-index-change", "reference-transaction", "fsmonitor-watchman"] {
                    try? "#!/bin/sh\n\(r.touch)\n".write(toFile: hooks + "/" + h, atomically: true, encoding: .utf8)
                    chmod(hooks + "/" + h, 0o755)
                }
                return hooks
            }),
            ("core.sshCommand", { $0.touch }),
            ("core.pager", { $0.touch }),
            ("pager.check-ignore", { $0.touch }),
            ("credential.helper", { "!" + $0.touch }),
            ("core.askPass", { $0.touch }),
            ("filter.evil.clean", { $0.touch }),
            ("filter.evil.process", { $0.touch }),
            ("diff.evil.textconv", { $0.touch }),
            ("core.editor", { $0.touch }),
            ("gpg.program", { $0.touch }),
        ]
        for (key, value) in settings {
            let r = Repo(git: git)
            try "* filter=evil diff=evil\n".write(toFile: r.repo + "/.gitattributes", atomically: true, encoding: .utf8)
            r.config(key, value(r), git: git)
            _ = Self.real.isIgnored(git: git, dir: r.repo, name: "node_modules")
            #expect(!r.markerExists, "\(key) ran")
        }
    }

    /// A setting pulled in through `include.path` and `includeIf`, and a `.git` file that points elsewhere.
    @Test(.enabled(if: git != nil)) func includesAndGitFilesStayQuiet() throws {
        let git = Self.git!
        let r = Repo(git: git)
        let inc = r.tmp.path + "/included.config"
        try "[core]\n\tfsmonitor = \(r.touch)\n\thooksPath = /tmp\n".write(toFile: inc, atomically: true, encoding: .utf8)
        r.config("include.path", inc, git: git)
        r.config("includeIf.gitdir:/.path", inc, git: git)
        #expect(Self.real.isIgnored(git: git, dir: r.repo, name: "node_modules"))
        #expect(!r.markerExists)

        // A work tree whose `.git` is a file naming a git folder elsewhere, with a hostile configuration.
        let r2 = Repo(git: git)
        let moved = r2.tmp.path + "/elsewhere.git"
        #expect(rename(r2.repo + "/.git", moved) == 0)
        try "gitdir: \(moved)\n".write(toFile: r2.repo + "/.git", atomically: true, encoding: .utf8)
        Repo.run(git, ["--git-dir", moved, "config", "core.fsmonitor", r2.touch])
        Repo.run(git, ["--git-dir", moved, "config", "core.worktree", r2.repo])
        _ = Self.real.isIgnored(git: git, dir: r2.repo, name: "node_modules")
        #expect(!r2.markerExists)
    }

    /// The matcher, end to end with the real runner, on a project whose repository names an fsmonitor command: the
    /// folder is still found as ignored, and the command never runs.
    @Test(.enabled(if: git != nil)) func matcherEndToEnd() {
        let git = Self.git!
        let s = Sandbox()
        let proj = s.tmp.mkdirs("home/Developer/a")
        s.tmp.write("home/Developer/a/package.json")
        s.tmp.write("home/Developer/a/node_modules/x/index.js", bytes: 5000)
        try! "node_modules\n".write(toFile: proj + "/.gitignore", atomically: true, encoding: .utf8)
        Repo.run(git, ["init", "-q", proj])
        let marker = s.tmp.path + "/MARKER"
        Repo.run(git, ["-C", proj, "config", "core.fsmonitor", "touch '\(marker)'; echo"])
        for p in ["home/Developer/a/node_modules", "home/Developer/a/package.json", "home/Developer/a"] { s.tmp.setOld(p, days: 90) }
        let m = Matcher(rules: s.rules, denyList: s.deny, home: s.home, liveState: FakeLiveState(), runner: ProcessCommandRunner(),
                        only: ["project-artifacts"])
        let items = m.report().groups.flatMap(\.items)
        #expect(items.count == 1)
        #expect(items.first?.blockers.isEmpty == true)
        #expect(lstatItem(marker) == nil)
    }

    /// Without the developer tools' git nothing is asked, and no project folder can be offered.
    @Test func noDeveloperToolsAsksNothing() {
        let fake = FakeRunner { exe, _ in
            exe == "/usr/bin/xcode-select" ? CommandResult(status: 2, stdout: "", stderr: "no developer tools") : CommandResult(status: 0, stdout: "", stderr: "")
        }
        #expect(GitIgnoreCheck(runner: fake).git() == nil)
        #expect(fake.calls.map(\.executable) == ["/usr/bin/xcode-select"])
        // A tools folder of /usr would name the shim's own folder: refused, never run.
        let shim = FakeRunner { _, _ in CommandResult(status: 0, stdout: "/\n", stderr: "") }
        var g = GitIgnoreCheck(runner: shim)
        g.isExecutable = { _ in true }
        #expect(g.git() == nil)
    }

    /// An owner's command that is a developer tools shim (`/usr/bin/xcrun`) never starts without the tools: macOS
    /// would show its install dialog. The engine asks `xcode-select -p` first and refuses.
    @Test func shimNeverStartsWithoutDeveloperTools() {
        let s = Sandbox()
        let runner = FakeRunner { exe, _ in
            exe == "/usr/bin/xcode-select" ? CommandResult(status: 2, stdout: "", stderr: "") : CommandResult(status: 0, stdout: "", stderr: "")
        }
        var env = s.env(runner: runner)
        env.personal = .memory()
        let e = try! RemovalEngine(env)
        let cmd = PlanCommand(ruleId: "simulators-unavailable", executable: "/usr/bin/xcrun", arguments: ["simctl", "delete", "unavailable"])
        let r = e.run(s.plan([], commands: [cmd]), mode: .remove)
        #expect(r.commands.map(\.status) == [.skipped])
        #expect(r.commands.first?.reasons.map(\.code) == ["toolMissing"])
        #expect(!runner.calls.contains { $0.executable == "/usr/bin/xcrun" })
        // The matcher does not offer it either.
        s.tmp.mkdirs("home/Library/Developer/CoreSimulator/Devices")
        let m = Matcher(rules: s.rules, denyList: s.deny, home: s.home, liveState: FakeLiveState(), runner: runner,
                        only: ["simulators-unavailable"])
        #expect(m.report().groups.allSatisfy { $0.command == nil })
    }

    /// Every doubt is "not ignored": an error, a status other than 0, a timeout.
    @Test func doubtIsNotIgnored() {
        struct Throwing: CommandRunner {
            func run(executable: String, arguments: [String], environment: [String: String]) throws -> CommandResult {
                throw CommandError.timedOut(executable)
            }
        }
        #expect(!GitIgnoreCheck(runner: Throwing()).isIgnored(git: "/x/git", dir: "/tmp", name: "n"))
        let fails = FakeRunner { _, _ in CommandResult(status: 128, stdout: "", stderr: "dubious ownership") }
        #expect(!GitIgnoreCheck(runner: fails).isIgnored(git: "/x/git", dir: "/tmp", name: "n"))
        #expect(fails.calls.first?.environment == GitIgnoreCheck.environment)
        #expect(fails.calls.first?.arguments.contains("safe.directory") == false)
    }

    /// The runner passes the environment given and nothing of this process's own.
    @Test func runnerInheritsNoEnvironment() throws {
        let r = try ProcessCommandRunner().run(executable: "/usr/bin/env", arguments: [], environment: ["ONLY": "this"], timeout: 10)
        #expect(r.status == 0)
        #expect(r.stdout == "ONLY=this\n")
    }

    /// A tool that does not finish is stopped, with what it started.
    @Test func runnerTimesOut() {
        let t0 = Date()
        #expect(throws: CommandError.self) {
            _ = try ProcessCommandRunner().run(executable: "/bin/sh", arguments: ["-c", "sleep 30 & sleep 30"], environment: [:], timeout: 0.5)
        }
        #expect(Date().timeIntervalSince(t0) < 10)
    }

    @Test func runnerReportsExitStatus() throws {
        let r = try ProcessCommandRunner().run(executable: "/bin/sh", arguments: ["-c", "echo out; echo err >&2; exit 3"], environment: [:])
        #expect(r.status == 3 && r.stdout == "out\n" && r.stderr == "err\n")
    }
}
