// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation

public struct CommandResult: Sendable, Equatable {
    public var status: Int32
    public var stdout: String
    public var stderr: String
    public init(status: Int32, stdout: String, stderr: String) {
        self.status = status; self.stdout = stdout; self.stderr = stderr
    }
}

/// Runs an external tool. The removal engine and the matcher only ever run tools through a runner they are
/// given, so tests pass a fake and never start the real tool.
///
/// Every tool oort clean starts, and why (audited 2026-12-05):
/// - `xcode-select -p`: where the developer tools are. Prints a path; never offers to install anything.
/// - git, as `GitIgnoreCheck` runs it: whether git ignores a project folder. Never `/usr/bin/git`, the shim that may
///   offer to install the tools; never with a repository's own programs (`GitIgnoreCheck`).
/// - `tmutil listlocalsnapshots`: the Overview's local snapshots. Fixed arguments.
/// - An owner's command a Junk rule names, with the rule's fixed arguments, only for this user's real home folder.
/// - Tune up's tools (`TuneUpTask.commands`), each on a person's press: `killall Finder` or `Dock`, `qlmanage -r`,
///   `atsutil databases -removeUser`, `diskutil verifyVolume`. Its three administrator tasks start no tool here: they
///   ask inside the app, with constant scripts only (`Sources/OortCleanCore/TuneUp/Elevation.swift`).
public protocol CommandRunner: Sendable {
    /// `executable` is an absolute path. `arguments` are passed as they are, with no shell.
    func run(executable: String, arguments: [String], environment: [String: String]) throws -> CommandResult
    /// The same, stopped after `timeout` seconds: the tool and every process it started are killed, and the call
    /// throws `CommandError.timedOut`. Nil waits for as long as the tool runs.
    func run(executable: String, arguments: [String], environment: [String: String], timeout: TimeInterval?) throws -> CommandResult
}

extension CommandRunner {
    /// Fakes in tests need only the call without a timeout.
    public func run(executable: String, arguments: [String], environment: [String: String], timeout: TimeInterval?) throws -> CommandResult {
        try run(executable: executable, arguments: arguments, environment: environment)
    }
}

public enum CommandError: Error, CustomStringConvertible, Equatable {
    case notAbsolute(String)
    case launchFailed(String)
    case timedOut(String)
    public var description: String {
        switch self {
        case .notAbsolute(let s): return "executable is not an absolute path: \(s)"
        case .launchFailed(let s): return "could not start the tool: \(s)"
        case .timedOut(let s): return "the tool did not finish in time and was stopped: \(s)"
        }
    }
}

/// Runs a tool with `posix_spawn`. No shell, the environment given and nothing else, standard input from
/// `/dev/null`, the root folder as its working folder, no open descriptor of this process but its two output pipes,
/// and its own process group, so a timeout stops the tool and everything it started.
public struct ProcessCommandRunner: CommandRunner {
    public init() {}

    public func run(executable: String, arguments: [String], environment: [String: String]) throws -> CommandResult {
        try run(executable: executable, arguments: arguments, environment: environment, timeout: nil)
    }

    public func run(executable: String, arguments: [String], environment: [String: String], timeout: TimeInterval?) throws -> CommandResult {
        guard executable.hasPrefix("/") else { throw CommandError.notAbsolute(executable) }
        var outFds: [Int32] = [-1, -1], errFds: [Int32] = [-1, -1]
        guard pipe(&outFds) == 0 else { throw CommandError.launchFailed(errnoText(errno)) }
        guard pipe(&errFds) == 0 else { close(outFds[0]); close(outFds[1]); throw CommandError.launchFailed(errnoText(errno)) }
        for fd in outFds + errFds { _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, outFds[1], 1)
        posix_spawn_file_actions_adddup2(&actions, errFds[1], 2)
        posix_spawn_file_actions_addchdir_np(&actions, "/")

        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        // Only the descriptors the actions name reach the tool; its own process group; default signals.
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
        posix_spawnattr_setpgroup(&attr, 0)
        var all = sigset_t(), none = sigset_t()
        sigfillset(&all); sigemptyset(&none)
        posix_spawnattr_setsigdefault(&attr, &all)
        posix_spawnattr_setsigmask(&attr, &none)

        let argv = ([executable] + arguments).map { strdup($0) } + [nil]
        let envp = environment.sorted { $0.key < $1.key }.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { for p in argv + envp { free(p) } }
        var pid: pid_t = 0
        let rc = posix_spawn(&pid, executable, &actions, &attr, argv, envp)
        close(outFds[1]); close(errFds[1])
        guard rc == 0 else {
            close(outFds[0]); close(errFds[0])
            throw CommandError.launchFailed(errnoText(rc))
        }

        // Read both pipes while the tool runs, so a full pipe cannot block it.
        let out = ReadBox(), err = ReadBox()
        let group = DispatchGroup()
        for (fd, box) in [(outFds[0], out), (errFds[0], err)] {
            group.enter()
            // A thread of its own, not the shared pool: on a busy Mac the pool can be full, the read would start
            // late, and a tool that ended in time would be reported as timed out.
            Thread.detachNewThread {
                box.set(FileHandle(fileDescriptor: fd, closeOnDealloc: true).readDataToEndOfFile())
                group.leave()
            }
        }
        let timer = TimerBox()
        if let timeout {
            let child = pid
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { timer.fire(child) }
        }
        // Wait for the end without reaping, so the process group's id stays this tool's while it is killed.
        var info = siginfo_t()
        while waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT) < 0 && errno == EINTR {}
        // With a timeout, whatever the tool left running in its group goes too.
        timer.exited(killGroup: timeout != nil ? pid : nil)
        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
        // A process that left the group may still hold a pipe: wait a little, never forever.
        if group.wait(timeout: timeout == nil ? .distantFuture : .now() + .seconds(2)) == .timedOut || timer.fired {
            throw CommandError.timedOut(executable)
        }
        let code: Int32 = (status & 0x7f) == 0 ? (status >> 8) & 0xff : 128 + (status & 0x7f)
        return CommandResult(status: code, stdout: String(decoding: out.get(), as: UTF8.self),
                             stderr: String(decoding: err.get(), as: UTF8.self))
    }
}

private final class ReadBox: @unchecked Sendable {
    private var data = Data()
    private let lock = NSLock()
    func set(_ d: Data) { lock.lock(); data = d; lock.unlock() }
    func get() -> Data { lock.lock(); defer { lock.unlock() }; return data }
}

/// Kills a tool's process group at its timeout, but only while the tool has not been reaped, so the id is still its.
private final class TimerBox: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    private var _fired = false
    func fire(_ pid: pid_t) {
        lock.lock(); defer { lock.unlock() }
        guard !done else { return }
        _fired = true
        killpg(pid, SIGKILL); kill(pid, SIGKILL)
    }
    func exited(killGroup pid: pid_t?) {
        lock.lock(); defer { lock.unlock() }
        done = true
        if let pid { killpg(pid, SIGKILL) }
    }
    var fired: Bool { lock.lock(); defer { lock.unlock() }; return _fired }
}

/// The environment every tool runs with: a fixed PATH and the given home. Nothing else is inherited.
public func pinnedEnvironment(home: String, extraPathDirs: [String] = []) -> [String: String] {
    let path = (extraPathDirs + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]).joined(separator: ":")
    return ["PATH": path, "HOME": home, "LANG": "en_US.UTF-8", "LC_ALL": "en_US.UTF-8"]
}

/// The developer tools macOS has selected. The tools in `/usr/bin` that belong to them (`git`, `xcrun` and others)
/// are shims: without the tools installed, starting one raises macOS's install dialog. oort clean never starts a
/// shim unless this finds the tools.
public enum DeveloperTools {
    /// The selected tools' folder, from `xcode-select -p`, which only prints a path and never offers to install.
    /// Nil when there are none, or the folder is not there.
    public static func folder(runner: CommandRunner) -> String? {
        guard let r = try? runner.run(executable: "/usr/bin/xcode-select", arguments: ["-p"],
                                      environment: ["PATH": "/usr/bin:/bin", "HOME": "/var/empty", "LANG": "C"], timeout: 5),
              r.status == 0 else { return nil }
        let dir = r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard dir.hasPrefix("/"), !dir.contains("\n") else { return nil }
        return dir
    }

    /// True when starting `executable` cannot raise the install dialog: it is not in `/usr/bin`, or the tools are
    /// there. Every tool oort clean starts from `/usr/bin` other than `xcode-select` and `tmutil` is asked about.
    public static func mayStart(_ executable: String, runner: CommandRunner, isDirectory: ((String) -> Bool)? = nil) -> Bool {
        let isDirectory = isDirectory ?? { p in lstatItem(p).map { $0.st_mode & S_IFMT == S_IFDIR } ?? false }
        guard executable.hasPrefix("/usr/bin/") else { return true }
        guard let dir = folder(runner: runner) else { return false }
        return isDirectory(dir)
    }
}

/// Asks git whether it ignores a project folder (SPEC section 3, `requireGitIgnored` in docs/RULES.md), so that no
/// program a repository or anyone's git settings name can run.
///
/// Decided 2026-12-05, after a review showed `git check-ignore` ran a repository's `core.fsmonitor` command: oort
/// clean keeps asking git, and hardens the call, rather than reading `.gitignore` files itself. Git's own answer is
/// the reference: nested ignore files, negation, anchoring, `**` and `info/exclude` all count, and a reader of our own
/// that answered "ignored" where git says not would offer source for removal. The call is closed instead:
/// - the real git of the developer tools (`xcode-select -p` + `/usr/bin/git`), never `/usr/bin/git`, the shim that
///   may raise an install dialog; without developer tools nothing is asked and no folder is offered;
/// - `-c` settings, which win over every configuration file, switch off every place git could run a program while
///   it answers: the file system monitor (`core.fsmonitor`, `core.useBuiltinFSMonitor`), hooks (`core.hooksPath`),
///   the pager; and empty the credential helpers and the ssh command;
/// - no system or global configuration (`GIT_CONFIG_NOSYSTEM`, `GIT_CONFIG_GLOBAL=/dev/null`, `HOME=/var/empty`), so
///   only the repository's own ignore files count; nothing of the caller's environment (no `GIT_*` variable) passes;
/// - `safe.directory` is never widened: a repository owned by someone else is refused by git, so not offered;
/// - no optional locks, standard input from `/dev/null`, and a timeout of `timeout` seconds.
/// Every doubt answers "not ignored": a timeout, an error, an exit status other than 0, a missing tool.
public struct GitIgnoreCheck: Sendable {
    public var runner: CommandRunner
    /// True for an executable regular file. Injected only so a test with a fake runner needs no developer tools.
    public var isExecutable: @Sendable (String) -> Bool = { p in
        guard let st = lstatItem(p) else { return false }
        return st.st_mode & S_IFMT == S_IFREG && st.st_mode & 0o111 != 0
    }
    public static let timeout: TimeInterval = 10

    public init(runner: CommandRunner) { self.runner = runner }

    /// The settings that win over every configuration file.
    public static let overrides: [String] = [
        "-c", "core.fsmonitor=false", "-c", "core.useBuiltinFSMonitor=false", "-c", "core.hooksPath=/dev/null",
        "-c", "core.pager=cat", "-c", "pager.check-ignore=false", "-c", "core.sshCommand=false", "-c", "credential.helper=",
        "-c", "core.untrackedCache=false",
    ]

    /// The whole environment git gets.
    public static let environment: [String: String] = [
        "PATH": "/usr/bin:/bin", "HOME": "/var/empty", "LANG": "C", "LC_ALL": "C",
        "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_ATTR_NOSYSTEM": "1",
        "GIT_OPTIONAL_LOCKS": "0", "GIT_TERMINAL_PROMPT": "0",
    ]

    /// The real git of the selected developer tools, or nil. Never the `/usr/bin` shim.
    public func git() -> String? {
        guard let dir = DeveloperTools.folder(runner: runner) else { return nil }
        let git = ((dir + "/usr/bin/git") as NSString).standardizingPath
        // Never the shim in /usr/bin, by name or through a link.
        guard !git.hasPrefix("/usr/bin/"), !(resolvedPath(git) ?? git).hasPrefix("/usr/bin/"), isExecutable(git) else { return nil }
        return git
    }

    /// The arguments for one folder.
    public static func arguments(dir: String, name: String) -> [String] {
        ["--no-pager"] + overrides + ["-C", dir, "check-ignore", "-q", "--", name]
    }

    /// The person's own global ignore files: git's default place (`~/.config/git/ignore`) and the `excludesfile` named
    /// in `~/.gitconfig`, when they exist. Read only to tell the person the true reason a folder is not offered; they
    /// never make a folder go, because the check above leaves them out on purpose.
    public static func globalIgnoreFiles(home: String) -> [String] {
        var out = [home + "/.config/git/ignore"]
        // Often a link into a dotfiles folder: followed only when it leads nowhere guarded (`SafePath`).
        if case .real(let conf) = SafePath.resolve(home + "/.gitconfig", home: home),
           let d = SmallFile.read(conf, max: SmallFile.plistMax), let text = String(data: d, encoding: .utf8) {
            for line in text.split(whereSeparator: \.isNewline) {
                let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count == 2, parts[0].lowercased() == "excludesfile" else { continue }
                var v = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                if v.hasPrefix("~/") { v = home + v.dropFirst() }
                if v.hasPrefix("/") { out.append(v) }
            }
        }
        return out.filter { p in lstatItem(p).map { $0.st_mode & S_IFMT == S_IFREG } ?? false }
    }

    /// True when git ignores `name` only through one of the person's global ignore files: asked again with the same
    /// closed call, naming that file as `core.excludesFile` (a list of patterns; it names no program). The folder is
    /// still not offered; this only gives the true reason.
    public func isIgnoredOnlyGlobally(git: String, dir: String, name: String, home: String) -> Bool {
        for f in Self.globalIgnoreFiles(home: home) {
            let args = ["--no-pager"] + Self.overrides + ["-c", "core.excludesFile=" + f, "-C", dir, "check-ignore", "-q", "--", name]
            if let r = try? runner.run(executable: git, arguments: args, environment: Self.environment, timeout: Self.timeout),
               r.status == 0 { return true }
        }
        return false
    }

    /// True only when git, run as above, says it ignores `name` inside `dir`.
    public func isIgnored(git: String, dir: String, name: String) -> Bool {
        guard let r = try? runner.run(executable: git, arguments: Self.arguments(dir: dir, name: name),
                                      environment: Self.environment, timeout: Self.timeout) else { return false }
        return r.status == 0
    }
}
