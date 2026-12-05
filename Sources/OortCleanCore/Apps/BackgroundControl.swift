// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Turning the person's own launch agents off and on, and stopping a removed app's agent before it is removed. Only
// launchd's own tool, `/bin/launchctl`, with fixed arguments, no shell, through `ProcessCommandRunner`, and only in
// this user's own session domain (`gui/<uid>`), which needs no administrator. The one part of an argument that is
// not fixed is the label, and the label is never taken from a file name: it is read again from the plist at the
// moment of the action, the plist must be a regular file directly in `~/Library/LaunchAgents` owned by this user,
// and the label must be the one the person was shown and contain only the characters launchd labels use.

import Darwin
import Foundation

/// What an item's page offers. One action at most.
public enum BackgroundOffer: String, Codable, Sendable {
    /// The person's own agent: stop it now and keep it from starting.
    case turnOff
    /// The person's own agent that is turned off: let it start again at the next login.
    case turnOn
    /// A removed app's agent: stop it, then remove its plist through the Apps engine, after the review.
    case remove
    /// Everything else: macOS's own place for it, Login Items & Extensions in System Settings.
    case openLoginItems

    public static func offer(_ i: BackgroundItem) -> BackgroundOffer {
        guard i.leaveAlone == nil, i.kind == .yourAgent, let l = i.label, BackgroundControl.isValidLabel(l) else { return .openLoginItems }
        if i.leftover != nil { return .remove }
        return i.turnedOff == true ? .turnOn : .turnOff
    }
}

/// What the app asks of launchd. A protocol so tests and the offscreen renders never start launchctl.
public protocol BackgroundControlling: Sendable {
    /// Labels launchd keeps turned off in this user's session. Nil when that cannot be read.
    func disabledLabels() -> Set<String>?
    func turnOff(path: String, label: String) throws
    func turnOn(path: String, label: String) throws
    /// Stops a running agent before its plist is removed. Not loaded counts as stopped.
    func stop(path: String, label: String) throws
}

public enum BackgroundControlError: Error, CustomStringConvertible, Equatable {
    case notYourAgent
    case labelChanged
    case badLabel
    case failed(String)

    public var description: String {
        switch self {
        case .notYourAgent: "It is not one of your own launch agents, so oort clean does not change it."
        case .labelChanged: "Its plist changed since it was shown. Look again."
        case .badLabel: "Its label is not one launchd uses."
        case .failed(let why): "launchd refused: \(why)"
        }
    }
}

/// The live control: `/bin/launchctl` in this user's session domain.
public struct BackgroundControl: BackgroundControlling {
    public var home: String
    public var uid: uid_t
    public var runner: CommandRunner

    public static let launchctl = "/bin/launchctl"
    /// launchctl runs with nothing of oort clean's environment.
    static let environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
    static let timeout: TimeInterval = 20

    public init(home: String, uid: uid_t = getuid(), runner: CommandRunner = ProcessCommandRunner()) {
        self.home = home; self.uid = uid; self.runner = runner
    }

    /// The characters launchd labels use in practice: letters, digits, dot, hyphen, underscore. No slash, so a label
    /// can never point the service target at another domain; no space and nothing a tool could read as an option.
    public static func isValidLabel(_ l: String) -> Bool {
        l.utf8.count <= 255 && l.range(of: "^[A-Za-z0-9][A-Za-z0-9._-]*$", options: .regularExpression) != nil
    }

    var domain: String { "gui/\(uid)" }

    /// The service target, built only from this user's id and a label checked against its plist.
    func target(path: String, label: String) throws -> String {
        guard Self.isValidLabel(label) else { throw BackgroundControlError.badLabel }
        try Self.checkPlist(path: path, label: label, home: home, uid: uid)
        return domain + "/" + label
    }

    /// The plist an action may touch: a regular file (not a link) directly in this user's `~/Library/LaunchAgents`,
    /// owned by this user, whose `Label`, read now, is the label shown.
    static func checkPlist(path: String, label: String, home: String, uid: uid_t) throws {
        let folder = home + "/Library/LaunchAgents"
        guard (path as NSString).deletingLastPathComponent == folder, path.hasSuffix(".plist"),
              !(path as NSString).lastPathComponent.hasPrefix(".") else { throw BackgroundControlError.notYourAgent }
        var st = stat()
        guard lstat(path, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_uid == uid else { throw BackgroundControlError.notYourAgent }
        var fst = stat()
        guard lstat(folder, &fst) == 0, fst.st_mode & S_IFMT == S_IFDIR else { throw BackgroundControlError.notYourAgent }
        guard LaunchAgentFacts.read(path)?.label == label else { throw BackgroundControlError.labelChanged }
    }

    func launchctl(_ arguments: [String]) throws -> CommandResult {
        do {
            return try runner.run(executable: Self.launchctl, arguments: arguments, environment: Self.environment, timeout: Self.timeout)
        } catch {
            throw BackgroundControlError.failed("\(error)")
        }
    }

    /// launchctl's answer for a service that is not loaded: 3 ("No such process") or 113 ("Could not find specified
    /// service"), by the launchctl versions this was written against. Not confirmed for every version.
    static let notLoaded: Set<Int32> = [3, 113]

    public func disabledLabels() -> Set<String>? {
        guard let r = try? launchctl(["print-disabled", domain]), r.status == 0 else { return nil }
        return Self.parseDisabled(r.stdout)
    }

    /// Lines of `print-disabled` look like `"com.example.agent" => disabled` (or `=> true` on older systems).
    static func parseDisabled(_ out: String) -> Set<String> {
        var labels = Set<String>()
        for line in out.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("\""), let close = t.dropFirst().firstIndex(of: "\""), let arrow = t.range(of: "=>") else { continue }
            let label = String(t[t.index(after: t.startIndex)..<close])
            let value = t[arrow.upperBound...].trimmingCharacters(in: .whitespaces)
            if value == "disabled" || value == "true" { labels.insert(label) }
        }
        return labels
    }

    public func stop(path: String, label: String) throws {
        let t = try target(path: path, label: label)
        let r = try launchctl(["bootout", t])
        guard r.status == 0 || Self.notLoaded.contains(r.status) else { throw BackgroundControlError.failed(Self.why(r)) }
    }

    /// Stops it now, then turns it off: "This state persists across boots" (launchctl(1), disable).
    public func turnOff(path: String, label: String) throws {
        try stop(path: path, label: label)
        let r = try launchctl(["disable", try target(path: path, label: label)])
        guard r.status == 0 else { throw BackgroundControlError.failed(Self.why(r)) }
    }

    /// Turns it on again. It starts at the next login, as any agent does.
    public func turnOn(path: String, label: String) throws {
        let r = try launchctl(["enable", try target(path: path, label: label)])
        guard r.status == 0 else { throw BackgroundControlError.failed(Self.why(r)) }
    }

    static func why(_ r: CommandResult) -> String {
        let e = r.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return "exit \(r.status)" + (e.isEmpty ? "" : ", " + String(e.prefix(200)))
    }
}
