// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The one place oort clean asks for an administrator (docs/SPEC.md section 3, rules 3 and 9). Only Tune up's three
// tasks that macOS refuses to a user come here, and only after a person's press in the app's window.
//
// How: one constant AppleScript line per task, `do shell script "<one constant line>" with prompt "<one constant
// sentence>" with administrator privileges`, run with NSAppleScript inside the app's own process. macOS shows its own
// password dialog (the `system.privilege.admin` right) and names the app in it. oort clean never sees, keeps or
// passes the password. The right is held by this process for that one ask and is asked for again at the next press.
// Nothing is put in place and nothing privileged stays.
//
// Threads: NSAppleScript runs on a thread of its own, one ask at a time, never on the main thread, so the window
// stays live while the dialog waits and while the task runs. The main thread must stay free while it runs: macOS's
// script check may wait for the main queue the first time.
//
// What this file may hold. scripts/budgets.tsv pins its SHA-256, so any change to it is a change to a budget line
// that a reviewer must read. Beside the pin, scripts/budgets.sh and BudgetsTests check: constant text only, no
// function here takes a string, a path or a number, nothing is joined or formatted, the three script lines and the
// way to them are private to this file. The task is a case of a closed enum, and each case returns a literal below.
// Tool paths are absolute and each tool runs under `env -i`, so the root shell passes no environment to it.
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

/// How an elevated task ended. A press of Don't Allow in the dialog is not a failure.
enum ElevationOutcome: Equatable, Sendable {
    case done
    case cancelled
    case failed(String)
}

/// What macOS answered one ask: no error number when the script ran to its end, else AppleScript's error number
/// and message (-128 is Don't Allow in the dialog; a tool's own failure is its exit code and its error text).
struct ElevationAnswer: Equatable, Sendable {
    var errorNumber: Int?
    var message: String
}

/// Asks macOS for one task. The live one is `Elevation.live`; tests pass one that records and never asks.
protocol ElevationAsking: Sendable {
    func ask(_ t: ElevatedTask) -> ElevationAnswer
}

enum Elevation {
    /// The live asker: the task's constant script, run with NSAppleScript in this process.
    static let live: any ElevationAsking = LiveAsker()

    /// Runs one task through `asker` and waits for it, the time in the dialog included. Never call it on the main
    /// thread: the dialog would freeze the window, and macOS's script check could wait on the main queue for ever.
    static func run(_ t: ElevatedTask, asker: any ElevationAsking) -> ElevationOutcome {
        if Thread.isMainThread { return .failed("It was asked on the main thread, so nothing ran.") }
        return outcome(asker.ask(t))
    }

    /// The answer as the row shows it: done, Don't Allow (back to rest), or the tool's own words.
    static func outcome(_ a: ElevationAnswer) -> ElevationOutcome {
        guard let n = a.errorNumber else { return .done }
        if n == -128 { return .cancelled }
        return .failed(plainWords(a.message))
    }

    /// One short line for the row: no control or format character (a newline, an escape, a direction mark), runs of
    /// space made one, at most 300 characters.
    static func plainWords(_ e: String) -> String {
        let space: Unicode.Scalar = " "
        let spaced = e.unicodeScalars.map { s -> Unicode.Scalar in
            switch s.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .spaceSeparator: return space
            default: return s
            }
        }
        var last = space
        let one = spaced.filter { s in
            defer { last = s }
            return s != space || last != space
        }
        let t = String(String.UnicodeScalarView(one)).trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? "It ended before macOS answered." : String(t.prefix(300))
    }

    /// Runs the task's script with NSAppleScript on a thread of its own, and waits for it. One at a time: the lock is
    /// held for the whole ask, so two asks never share AppleScript (Apple's rule for NSAppleScript off the main thread).
    private struct LiveAsker: ElevationAsking {
        func ask(_ t: ElevatedTask) -> ElevationAnswer {
            Elevation.serial.lock()
            defer { Elevation.serial.unlock() }
            let box = AnswerBox()
            let done = DispatchSemaphore(value: 0)
            let thread = Thread {
                box.answer = Elevation.execute(Elevation.script(t))
                done.signal()
            }
            thread.name = "oort clean administrator task"
            thread.stackSize = 8 << 20
            thread.start()
            done.wait()
            return box.answer ?? ElevationAnswer(errorNumber: -1, message: "")
        }
    }

    private final class AnswerBox: @unchecked Sendable { var answer: ElevationAnswer? }
    private static let serial = NSLock()

    /// One run of one constant script. The answer is AppleScript's own: a result, or an error number and message.
    private static func execute(_ source: String) -> ElevationAnswer {
        guard let s = NSAppleScript(source: source) else { return ElevationAnswer(errorNumber: -1, message: "") }
        var info: NSDictionary?
        _ = s.executeAndReturnError(&info)
        guard let info else { return ElevationAnswer(errorNumber: nil, message: "") }
        let n = (info[NSAppleScript.errorNumber] as? NSNumber)?.intValue ?? -1
        let m = info[NSAppleScript.errorMessage] as? String ?? ""
        return ElevationAnswer(errorNumber: n, message: m)
    }

    /// The constant script of a task.
    private static func script(_ t: ElevatedTask) -> String {
        switch t {
        case .flushDNS: flushDNSScript
        case .emptyDiskCache: emptyDiskCacheScript
        case .rebuildSpotlight: rebuildSpotlightScript
        }
    }

    private static let flushDNSScript = #"do shell script "/usr/bin/env -i /usr/bin/dscacheutil -flushcache && /usr/bin/env -i /usr/bin/killall -HUP mDNSResponder" with prompt "oort clean asks for an administrator to flush the DNS cache." with administrator privileges"#

    private static let emptyDiskCacheScript = #"do shell script "/usr/bin/env -i /usr/sbin/purge" with prompt "oort clean asks for an administrator to empty the disk cache." with administrator privileges"#

    private static let rebuildSpotlightScript = #"do shell script "/usr/bin/env -i /usr/bin/mdutil -E /System/Volumes/Data" with prompt "oort clean asks for an administrator to rebuild the Spotlight index." with administrator privileges"#
}
