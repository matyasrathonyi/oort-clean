// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// What the app may see, and the first-launch choice (SPEC section 8, the owner's decision of 2026-12-04): full
// access, or folder by folder. The real state is read again at every launch; a saved answer is never trusted alone,
// because access can be taken back in System Settings at any time.

import AppKit
import Foundation
import Observation
import OortCleanCore

/// What the person chose on the first-launch screen.
public enum AccessChoice: String, Codable, Sendable {
    /// Full Disk Access. Recorded only once macOS really gave it.
    case full
    /// macOS asks for Desktop, Documents and Downloads one after another.
    case folders
}

/// macOS's answer for one of the folders it asks about.
public enum FolderAnswer: String, Codable, Sendable {
    case allowed, refused
}

/// The choice and macOS's answers, as last seen.
public struct AccessRecord: Codable, Equatable, Sendable {
    public var choice: AccessChoice?
    /// By folder name (`AccessModel.folders`).
    public var answers: [String: FolderAnswer] = [:]
    public init(choice: AccessChoice? = nil, answers: [String: FolderAnswer] = [:]) {
        self.choice = choice; self.answers = answers
    }
    /// The folders macOS allowed, in the order they are asked.
    public var allowed: [String] { AccessModel.folders.filter { answers[$0] == .allowed } }
    public var refused: [String] { AccessModel.folders.filter { answers[$0] == .refused } }
}

/// Where the record is kept between launches.
public struct AccessStore: Sendable {
    public var load: @Sendable () -> AccessRecord
    public var save: @Sendable (AccessRecord) -> Void
    public init(load: @escaping @Sendable () -> AccessRecord, save: @escaping @Sendable (AccessRecord) -> Void) {
        self.load = load; self.save = save
    }

    public static let defaultsKey = "OortCleanAccess"

    /// The app's preferences.
    public static let preferences = AccessStore(
        load: {
            guard let d = UserDefaults.standard.data(forKey: defaultsKey),
                  let v = try? JSONDecoder().decode(AccessRecord.self, from: d) else { return AccessRecord() }
            return v
        },
        save: { v in
            guard RealHomeGuard.allowsPreferences(defaultsKey) else { return }
            UserDefaults.standard.set(try? JSONEncoder().encode(v), forKey: defaultsKey)
        })

    /// In memory only, for tests, the renders and dummy mode.
    public static func memory(_ initial: AccessRecord = AccessRecord()) -> AccessStore {
        final class Box: @unchecked Sendable { var v = AccessRecord(); let lock = NSLock() }
        let b = Box(); b.v = initial
        return AccessStore(load: { b.lock.lock(); defer { b.lock.unlock() }; return b.v },
                           save: { v in b.lock.lock(); b.v = v; b.lock.unlock() })
    }
}

@MainActor @Observable
public final class AccessModel {
    /// The folders macOS asks about one by one, in the order they are asked. Equal to `ProtectedPlaces.askable`.
    public nonisolated static let folders = ProtectedPlaces.askable

    public enum Screen: Equatable, Sendable {
        /// The app's tabs.
        case none
        /// The two choices.
        case choice
        /// System Settings is open at Full Disk Access; the screen moves on by itself when access appears.
        case waiting
    }

    public private(set) var screen: Screen
    /// True when macOS gives this app Full Disk Access now.
    public private(set) var fullAccess: Bool
    public private(set) var record: AccessRecord
    /// The folder macOS is asking about now, while the folder-by-folder questions run.
    public private(set) var asking: String?
    /// Set when full access has not appeared some time after System Settings opened, or when the person came back
    /// to the app without it: macOS may give it only after one relaunch.
    public private(set) var relaunchHint = false
    /// Called when the app may see more than before, outside the first launch: the Map and Junk read again.
    public var onGained: (@MainActor () async -> Void)?
    /// How often the waiting screen looks for full access, and after how long it offers the relaunch.
    public var pollSeconds: Double = 1
    public var hintSeconds: Double = 12

    public let services: Services
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var watch: Task<Void, Never>?
    /// Refused folders the person went to allow in System Settings: looked at again when the app is active again.
    private var recheck: Set<String> = []
    @ObservationIgnored nonisolated(unsafe) private var activeObserver: NSObjectProtocol?

    public init(services: Services) {
        self.services = services
        var r = services.access.load()
        let full = services.fullDiskAccess()
        fullAccess = full
        // What macOS says now wins over what was saved.
        if full && r.choice != .full { r.choice = .full; services.access.save(r) }
        record = r
        screen = !full && r.choice == nil ? .choice : .none
        activeObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil,
                                                                queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.becameActive() }
        }
    }

    deinit {
        if let o = activeObserver { NotificationCenter.default.removeObserver(o) }
    }

    // MARK: state

    /// The folders macOS refused, in order. Never asked again by the app.
    public var refused: [String] { fullAccess ? [] : record.refused }
    /// The folders macOS has not been asked about yet.
    public var notAsked: [String] { Self.folders.filter { record.answers[$0] == nil } }
    /// True when part of the disk is not looked at.
    public var partial: Bool { !fullAccess }

    /// Reads the real state again: full access, and each folder macOS allowed before. A folder refused before is not
    /// opened (it would never be asked again by macOS anyway), and a folder never asked is not opened either.
    public func refresh() async {
        fullAccess = services.fullDiskAccess()
        if fullAccess {
            if record.choice != .full { record.choice = .full; services.access.save(record) }
            return
        }
        let probe = services.canOpenFolder, home = services.home
        for name in record.allowed {
            let ok = await Task.detached(priority: .userInitiated) { probe(home + "/" + name) }.value
            if !ok { record.answers[name] = .refused }
        }
        services.access.save(record)
    }

    /// Returns at once unless the choice screen is up at launch; then returns when the person has chosen.
    public func waitUntilChosen() async {
        guard screen != .none else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func leave() {
        watch?.cancel(); watch = nil
        relaunchHint = false
        screen = .none
        let w = waiters
        waiters = []
        w.forEach { $0.resume() }
        if w.isEmpty, let g = onGained { Task { await g() } }
    }

    // MARK: choices

    /// "Allow full access": opens System Settings at Full Disk Access and waits for it.
    public func chooseFull() {
        services.openSettings(Services.fullDiskAccessURL)
        screen = .waiting
        relaunchHint = false
        watch?.cancel()
        let poll = pollSeconds, hint = hintSeconds
        watch = Task { [weak self] in
            var waited = 0.0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(poll))
                waited += poll
                guard let self, self.screen == .waiting else { return }
                if self.checkFull() { return }
                if waited >= hint { self.relaunchHint = true }
            }
        }
    }

    /// Opens System Settings at Full Disk Access again, from the waiting screen.
    public func openFullAccessSettings() { services.openSettings(Services.fullDiskAccessURL) }

    /// Back from the waiting screen to the two choices.
    public func back() {
        watch?.cancel(); watch = nil
        relaunchHint = false
        screen = .choice
    }

    /// "Ask me folder by folder". The questions come at the start of the scan (`askRemaining`).
    public func chooseFolders() {
        record.choice = .folders
        services.access.save(record)
        let fromLaunch = !waiters.isEmpty
        leave()
        // Chosen again later from the Map or Settings: ask what was never asked, now.
        if !fromLaunch { Task { if await askRemaining() { await onGained?() } } }
    }

    /// Shows the two choices again, from the Map's line or from Settings.
    public func reopen() {
        guard screen == .none else { return }
        screen = .choice
    }

    /// Closes the choices without a change, when they were opened again later. At first launch there is no such way:
    /// one of the two choices is the way in.
    public var canClose: Bool { waiters.isEmpty && record.choice != nil }
    public func close() { guard canClose else { return }; watch?.cancel(); watch = nil; relaunchHint = false; screen = .none }

    /// Asks macOS for each folder never asked before, one after another, each waiting for the person's answer.
    /// Returns true when one was allowed. Only with the folder-by-folder choice, and never for a refused folder.
    public func askRemaining() async -> Bool {
        guard record.choice == .folders, !fullAccess, asking == nil else { return false }
        let open = services.canOpenFolder, home = services.home
        var gained = false
        for name in notAsked {
            asking = name
            let ok = await Task.detached(priority: .userInitiated) { open(home + "/" + name) }.value
            record.answers[name] = ok ? .allowed : .refused
            services.access.save(record)
            gained = gained || ok
        }
        asking = nil
        return gained
    }

    /// A refused folder: macOS does not ask twice, so this opens System Settings where the person can allow it.
    /// When the app is active again, that folder alone is looked at once more.
    public func allowLater(_ name: String) {
        guard record.answers[name] == .refused else { return }
        recheck.insert(name)
        services.openSettings(Services.filesAndFoldersURL)
    }

    // MARK: watching

    /// True, and leaves the waiting screen, when full access is there now.
    @discardableResult func checkFull() -> Bool {
        guard services.fullDiskAccess() else { return false }
        fullAccess = true
        record.choice = .full
        services.access.save(record)
        leave()
        return true
    }

    func becameActive() {
        if screen == .waiting, !checkFull() { relaunchHint = true }
        guard !recheck.isEmpty, !fullAccess else { return }
        let names = recheck
        recheck = []
        let probe = services.canOpenFolder, home = services.home
        Task {
            var gained = false
            for name in Self.folders where names.contains(name) {
                let ok = await Task.detached(priority: .userInitiated) { probe(home + "/" + name) }.value
                if ok { record.answers[name] = .allowed; gained = true }
            }
            services.access.save(record)
            if gained, screen == .none { await onGained?() }
        }
    }

    /// "Open again": the app quits and opens once more, for when macOS gives full access only after a relaunch.
    public func relaunch() { services.relaunch() }

    // MARK: words

    /// The card's words (SPEC section 8). The last words of a sentence are tied, so no line ends on one word alone.
    public static let title = "Let oort clean see your disk"
    public static let why = "macOS keeps Documents, Mail, the Trash and more closed to apps. Full Disk Access opens them, so the scan covers the\u{00A0}whole\u{00A0}disk."
    /// What stays true with full access. The first is about the person's files, so it holds while the app asks whether
    /// a newer version exists (SPEC section 7).
    public static let promises: [(mark: OortIcon, words: String)] = [
        (.privacy, "Nothing about your files leaves this Mac."),
        (.check, "Nothing is removed until you press a button."),
        (.settings, "Turn it off any time in System Settings."),
    ]
    public static let waitingTitle = "Turn on oort clean"
    public static let waitingLine = "System Settings is open. Turn on oort clean in the list, and this closes\u{00A0}by\u{00A0}itself."
    public static let waitingWords = "Waiting for full access"
    public static let relaunchLine = "macOS may need oort clean to open again."
    /// What VoiceOver reads for the picture of the list in System Settings.
    public static let pictureLabel = "In the list, find oort clean and turn its switch on."

    /// "Desktop", "Desktop and Documents", "Desktop, Documents and Downloads".
    public static func list(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        default: return names.dropLast().joined(separator: ", ") + " and " + names.last!
        }
    }

    /// The line under the Map when part of the disk is not looked at. Nil with full access.
    public var mapLine: String? {
        guard !fullAccess else { return nil }
        let r = refused
        // Named for the cause, as the hatched block is ("Needs Full Disk Access"; the lead, 2026-12-08).
        if r.isEmpty { return "The hatched part needs Full Disk Access." }
        // One list, one "and": "Desktop, Documents, Downloads and the hatched part".
        return "\(Self.list(r + ["the hatched part"])) need Full Disk Access."
    }

    /// The folder-by-folder choice after macOS was refused: "Documents was refused.", "Desktop and Documents were
    /// refused.", with what to do.
    public static func refusedLine(_ r: [String]) -> String {
        let one = r.count == 1
        return "\(list(r)) \(one ? "was" : "were") refused. macOS asks once, so allow \(one ? "it" : "them") in System Settings."
    }

    /// One line for Settings: the real state now.
    public var stateLine: String {
        if fullAccess { return "Full access is on. You can turn it off in System Settings." }
        switch record.choice {
        case .full: return "Full access is off in System Settings, so part of the disk is not looked at."
        case .folders:
            let a = record.allowed, r = record.refused
            var parts: [String] = []
            if !a.isEmpty { parts.append("\(Self.list(a)) allowed") }
            if !r.isEmpty { parts.append("\(Self.list(r)) not looked at") }
            return parts.isEmpty ? "Folder by folder." : "Folder by folder: " + parts.joined(separator: ", ") + "."
        case nil: return "Not chosen yet."
        }
    }

    /// The line over "Ask me folder by folder": how many questions macOS will ask, and for what.
    public var foldersLine: String {
        let n = notAsked
        let words = ["no more times", "once", "twice", "three times"]
        if n.isEmpty { return "macOS asked already: \(Self.list(record.allowed).isEmpty ? "nothing was allowed" : Self.list(record.allowed) + " allowed")." }
        return "Or let macOS ask \(words[min(n.count, 3)]): \(Self.list(n))."
    }
}
