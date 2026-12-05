// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation

/// The app's own folder under Application Support: the scan index and the holding folder live in it.
public enum AppSupport {
    /// "oort clean". The Dev build names its own folder in its Info.plist (`OortCleanSupportFolder`, "oort clean Dev"),
    /// so it never shares the index or the holding folder with a released copy on the same Mac.
    public static let folderName: String = {
        if let n = Bundle.main.object(forInfoDictionaryKey: "OortCleanSupportFolder") as? String, !n.isEmpty, !n.contains("/") { return n }
        return "oort clean"
    }()

    /// The folder relative to the home folder.
    public static var relative: String { "Library/Application Support/" + folderName }
}

/// Keeps processes that must never write this Mac's own `~/Library` from doing it: the tests, the offscreen
/// renderer (`oortclean-shots`) and the Dev app's dummy mode (decided 2026-12-05, after the renderer left a chosen
/// folders file, a proposals folder and a preferences file in a real home). Every write of oort clean's own files
/// (the index, the agents' share, proposals, the holding folder) and of its preferences asks `allows` first.
///
/// In a test process it is on from the start, and fatal: a write under the real home's Library stops the run with
/// the path. The renderer turns it on, fatal, as its first act. The Dev app turns it on, not fatal, in dummy mode:
/// the write is refused and logged.
public enum RealHomeGuard {
    public enum Mode: Sendable { case off, refuse, fatal }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var _mode: Mode = isTestProcess ? .fatal : .off

    public static var mode: Mode {
        get { lock.lock(); defer { lock.unlock() }; return _mode }
        set { lock.lock(); _mode = newValue; lock.unlock() }
    }

    /// True in a process that runs this package's tests.
    public static let isTestProcess: Bool = {
        let p = ProcessInfo.processInfo
        return p.environment["XCTestConfigurationFilePath"] != nil || p.environment["XCTestSessionIdentifier"] != nil
            || p.processName == "xctest" || p.processName.hasPrefix("swiftpm-testing-helper")
            || Bundle.main.bundlePath.hasSuffix(".xctest") || p.arguments.contains { $0.hasSuffix(".xctest") }
    }()

    /// This user's real home folder, from the user database, not from `HOME`.
    public static let realHome: String = {
        guard let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir else { return "" }
        return String(cString: dir)
    }()

    /// True when `path` is the real home's Library or inside it, by path or once resolved.
    public static func isUnderRealLibrary(_ path: String) -> Bool {
        let lib = realHome + "/Library"
        guard !realHome.isEmpty else { return true }
        func under(_ p: String) -> Bool { p == lib || p.hasPrefix(lib + "/") }
        if under(path) { return true }
        // The nearest folder that exists, resolved, so a symlink cannot hide the place.
        var p = path
        while !p.isEmpty && p != "/" {
            if let r = resolvedPath(p) { return under(r + String(path.dropFirst(p.count))) }
            p = (p as NSString).deletingLastPathComponent
        }
        return false
    }

    /// Whether a write to `path` may happen. With the guard fatal, a write under the real Library stops the process.
    public static func allows(_ path: String) -> Bool {
        let m = mode
        guard m != .off, isUnderRealLibrary(path) else { return true }
        if m == .fatal { fatalError("oort clean: refused to write under this Mac's real ~/Library from a test or render: \(path)") }
        FileHandle.standardError.write(Data("oort clean: refused to write \(path) in dummy mode\n".utf8))
        return false
    }

    /// Whether the app's preferences (in `~/Library/Preferences`) may be written.
    public static func allowsPreferences(_ what: String) -> Bool {
        allows(realHome + "/Library/Preferences/" + what)
    }

    public struct Refused: Error, CustomStringConvertible {
        public var path: String
        public var description: String { "refused to write under this Mac's real ~/Library: \(path)" }
    }

    /// Throws instead of writing.
    public static func check(_ path: String) throws { guard allows(path) else { throw Refused(path: path) } }
}
