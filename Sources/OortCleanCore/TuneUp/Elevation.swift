// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The one place oort clean asks for an administrator (docs/SPEC.md section 3, rules 3 and 9). Only Tune up's three
// tasks that macOS refuses to a user come here, and only after a person's press in the app's window.
//
// How: macOS's script runner, /usr/bin/osascript, started by `ProcessCommandRunner` (no shell for it, an environment
// set whole, standard input from /dev/null, its own process group), with one constant script per task. The script is
// `do shell script "<one constant line>" with prompt "<one constant sentence>" with administrator privileges`. macOS
// shows its own password dialog (the `system.privilege.admin` right); oort clean never sees, keeps or passes the
// password. The right is held by that osascript process only (the rule is not shared between processes) and ends
// when it exits, a moment after the task. Nothing is installed and nothing privileged stays.
//
// What this file may hold, checked by scripts/budgets.sh and BudgetsTests: constant text only. No value is ever
// joined into a script: there is no function here that takes a string, a path or a number. The task is a case of a
// closed enum, and each case returns a literal below. Tool paths are absolute and each tool runs under `env -i`, so
// the root shell passes no environment to it.
//
// This bends SPEC rule 3 (no shell): `do shell script` runs `/bin/sh -c` with the constant line. The exception is
// narrow and written in SPEC: only here, only these three lines.

import Foundation

/// The tasks that need an administrator. Closed: a new one is a new case and a new constant here, reviewed as code.
public enum ElevatedTask: String, CaseIterable, Sendable {
    /// `dscacheutil -flushcache`, then `killall -HUP mDNSResponder`: the resolver forgets the names it remembered.
    case flushDNS
    /// `purge`: the disk cache is emptied.
    case emptyDiskCache
    /// `mdutil -E /System/Volumes/Data`: the Spotlight index of the startup disk's data volume, where the person's
    /// files are, is erased and rebuilt. (`mdutil -E /` left that index untouched in a macOS 27.2 guest.)
    case rebuildSpotlight
}

/// How an elevated task ended. A press of Cancel in the dialog is not a failure.
public enum ElevationOutcome: Equatable, Sendable {
    case done
    case cancelled
    case failed(String)
}

public enum Elevation {
    /// macOS's own script runner.
    public static let tool = "/usr/bin/osascript"
    /// Its whole environment. Nothing of oort clean's own passes.
    public static let environment: [String: String] = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
    /// The dialog waits for the person; past this the runner stops it and everything it started.
    public static let timeout: TimeInterval = 900

    /// The arguments for one task: `-e` and its constant script. Nothing else.
    public static func arguments(_ t: ElevatedTask) -> [String] { ["-e", script(t)] }

    /// The constant script of a task.
    public static func script(_ t: ElevatedTask) -> String {
        switch t {
        case .flushDNS: flushDNSScript
        case .emptyDiskCache: emptyDiskCacheScript
        case .rebuildSpotlight: rebuildSpotlightScript
        }
    }

    static let flushDNSScript = #"do shell script "/usr/bin/env -i /usr/bin/dscacheutil -flushcache && /usr/bin/env -i /usr/bin/killall -HUP mDNSResponder" with prompt "oort clean asks for an administrator to flush the DNS cache." with administrator privileges"#

    static let emptyDiskCacheScript = #"do shell script "/usr/bin/env -i /usr/sbin/purge" with prompt "oort clean asks for an administrator to empty the disk cache." with administrator privileges"#

    static let rebuildSpotlightScript = #"do shell script "/usr/bin/env -i /usr/bin/mdutil -E /System/Volumes/Data" with prompt "oort clean asks for an administrator to rebuild the Spotlight index." with administrator privileges"#

    /// Runs one task through `runner` and waits for it, the time in the dialog included.
    public static func run(_ t: ElevatedTask, runner: CommandRunner) -> ElevationOutcome {
        let r: CommandResult
        do {
            r = try runner.run(executable: tool, arguments: arguments(t), environment: environment, timeout: timeout)
        } catch CommandError.timedOut {
            return .failed("No answer came in 15 minutes, so it was stopped.")
        } catch {
            return .failed("It could not start: " + String(describing: error))
        }
        return outcome(r)
    }

    /// osascript's answer: exit 0 is done; error -128 is Cancel in the dialog; any other error is the tool's own words.
    static func outcome(_ r: CommandResult) -> ElevationOutcome {
        if r.status == 0 { return .done }
        let e = r.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if e.hasSuffix("(-128)") { return .cancelled }
        return .failed(plainWords(e))
    }

    /// "0:123: execution error: Unable to purge disk buffers: Operation not permitted (1)" becomes "Unable to purge
    /// disk buffers: Operation not permitted".
    static func plainWords(_ e: String) -> String {
        var s = Substring(e)
        if let r = s.range(of: "execution error: ") { s = s[r.upperBound...] }
        if s.hasSuffix(")"), let open = s.lastIndex(of: "("), open > s.startIndex,
           s[s.index(after: open)..<s.index(before: s.endIndex)].allSatisfy({ $0 == "-" || $0.isNumber }) {
            s = s[..<open]
        }
        let t = s.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? "It ended before macOS answered." : String(t.prefix(300))
    }
}
