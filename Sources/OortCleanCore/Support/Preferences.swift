// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The person's preferences (docs/SPEC.md, "Settings"). Each one has one definition here: its key, its default and
// its type. A stored value that is missing, of another type or out of range reads as the default. The app keeps them
// in its own preferences; tests, the renders and the Dev build's dummy mode keep them in memory. The command-line
// tool reads the released app's preferences and never writes them.
//
// No preference here weakens a safety rule (SPEC section 3): none turns off the review of a person's own files, the
// deny list, the last-copy guard or the identity check at removal.

import Foundation

/// One preference: where it is kept, what it is when nothing valid is stored, and how a stored value is read.
public struct Preference<Value: Sendable & Equatable>: Sendable {
    public let key: String
    public let defaultValue: Value
    let decode: @Sendable (Any) -> Value?
    let encode: @Sendable (Value) -> Any

    public init(key: String, defaultValue: Value, decode: @escaping @Sendable (Any) -> Value?, encode: @escaping @Sendable (Value) -> Any) {
        self.key = key; self.defaultValue = defaultValue; self.decode = decode; self.encode = encode
    }

    /// The stored value as this preference reads it: the default when it is missing or malformed.
    public func read(_ stored: Any?) -> Value {
        guard let stored, let v = decode(stored) else { return defaultValue }
        return v
    }
}

extension Preference where Value == Bool {
    /// A switch. Only a stored boolean counts; a number or a string reads as the default.
    public static func bool(_ key: String, _ defaultValue: Bool) -> Preference<Bool> {
        Preference(key: key, defaultValue: defaultValue,
                   decode: { v in
                       // UserDefaults hands back NSNumber; only a real boolean counts, not 0 or 1 stored as a number.
                       guard let n = v as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return nil }
                       return n.boolValue
                   },
                   encode: { $0 })
    }
}

extension Preference where Value == Int {
    /// A whole number in `range`. A value out of range reads as the default.
    public static func int(_ key: String, _ defaultValue: Int, in range: ClosedRange<Int>) -> Preference<Int> {
        Preference(key: key, defaultValue: defaultValue,
                   decode: { v in
                       guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
                       let i = n.intValue
                       return range.contains(i) && Double(i) == n.doubleValue ? i : nil
                   },
                   encode: { $0 })
    }

    /// One of a fixed set of whole numbers (the choices a menu offers). Anything else reads as the default.
    public static func choice(_ key: String, _ defaultValue: Int, of choices: [Int]) -> Preference<Int> {
        Preference(key: key, defaultValue: defaultValue,
                   decode: { v in
                       guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), choices.contains(n.intValue),
                             Double(n.intValue) == n.doubleValue else { return nil }
                       return n.intValue
                   },
                   encode: { $0 })
    }
}

extension Preference where Value == [String: Bool] {
    /// A map of names to switches. Entries that are not booleans are dropped; anything else reads as the default.
    public static func flags(_ key: String) -> Preference<[String: Bool]> {
        Preference(key: key, defaultValue: [:],
                   decode: { v in
                       guard let d = v as? [String: Any] else { return nil }
                       var out: [String: Bool] = [:]
                       for (k, x) in d {
                           if let n = x as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { out[k] = n.boolValue }
                       }
                       return out
                   },
                   encode: { $0 })
    }
}

/// Where preferences are kept: the app's own preferences, another app's (read only, for the command-line tool), or
/// memory.
public struct PreferenceStore: Sendable {
    let readRaw: @Sendable (String) -> Any?
    let writeRaw: @Sendable (String, Any?) -> Void
    /// False when this store only reads (the command-line tool's view of the app's preferences).
    public let writable: Bool

    public init(read: @escaping @Sendable (String) -> Any?, write: @escaping @Sendable (String, Any?) -> Void, writable: Bool = true) {
        readRaw = read; writeRaw = write; self.writable = writable
    }

    public func get<V>(_ p: Preference<V>) -> V { p.read(readRaw(p.key)) }

    /// Stores a value. Storing the default removes the key, so a later change of the default reaches the person who
    /// never chose otherwise.
    public func set<V>(_ p: Preference<V>, _ v: V) {
        guard writable else { return }
        writeRaw(p.key, v == p.defaultValue ? nil : p.encode(v))
    }

    public func reset<V>(_ p: Preference<V>) { guard writable else { return }; writeRaw(p.key, nil) }

    /// What is stored under a key, as it is: for tests of malformed values.
    public func raw(_ key: String) -> Any? { readRaw(key) }
    public func setRaw(_ key: String, _ v: Any?) { writeRaw(key, v) }

    /// In memory, for tests, the renders and the Dev build's dummy mode.
    public static func memory() -> PreferenceStore {
        final class Box: @unchecked Sendable { var v: [String: Any] = [:]; let lock = NSLock() }
        let b = Box()
        return PreferenceStore(read: { k in b.lock.lock(); defer { b.lock.unlock() }; return b.v[k] },
                               write: { k, v in b.lock.lock(); b.v[k] = v; b.lock.unlock() })
    }

    /// This process's own preferences. A write that would reach this Mac's real `~/Library` from a test or a render
    /// is stopped (`RealHomeGuard`).
    public static let app = PreferenceStore(
        read: { UserDefaults.standard.object(forKey: $0) },
        write: { k, v in
            guard RealHomeGuard.allowsPreferences(k) else { return }
            if let v { UserDefaults.standard.set(v, forKey: k) } else { UserDefaults.standard.removeObject(forKey: k) }
        })

    /// Another app's preferences, read only: the command-line tool reads the released app's.
    public static func reading(domain: String) -> PreferenceStore {
        PreferenceStore(read: { k in
            // A fresh read each time, so a change in the app reaches the next command.
            CFPreferencesCopyAppValue(k as CFString, domain as CFString)
        }, write: { _, _ in }, writable: false)
    }
}

/// Every preference of oort clean, in one place.
public enum Prefs {
    /// The released app's preferences domain; the Dev build's adds `.dev`.
    public static let appDomain = "com.oortdrive.clean"

    // Cleaning
    /// "Keep removed things for 7 days" (SPEC rule 8). Off: a clean frees the space at once.
    public static let keepRemoved = Preference.bool("OortCleanKeepRemoved", false)
    /// Junk's ticks by default, per rule id, where the person chose other than the rule's own default. A rule whose
    /// items are the person's own files is never ticked by default, whatever is stored (`JunkTickDefaults`).
    public static let junkTicks = Preference.flags("OortCleanJunkTicks")
    /// "Ask before every clean": Junk's and the Overview's Clean open the exact list first.
    public static let askBeforeClean = Preference.bool("OortCleanAskBeforeClean", false)

    // Files
    /// What counts as large in the Largest list, in MB. 1 lists every file the read keeps (1 MB and more).
    public static let largeMinMB = Preference.choice("OortCleanLargeMinMB", 1, of: largeChoices)
    public static let largeChoices = [1, 10, 100, 1000]
    /// When a file counts as old, in days.
    public static let oldAfterDays = Preference.choice("OortCleanOldAfterDays", 365, of: oldChoices)
    public static let oldChoices = [182, 365, 730]
    /// The least size of a file Duplicates compares, in MB.
    public static let duplicatesMinMB = Preference.choice("OortCleanDuplicatesMinMB", 1, of: duplicatesChoices)
    public static let duplicatesChoices = [1, 10, 100, 1000]
    /// Whether Largest and Old list hidden files (a name that starts with a dot, or inside such a folder).
    public static let listHidden = Preference.bool("OortCleanListHidden", true)

    // Scanning
    /// Read the disk when the app opens. Off (the default since 2026-12-07, the owner): nothing is read until the
    /// person presses Scan; the result of the last scan shows, with its age.
    public static let scanAtOpen = Preference.bool("OortCleanScanAtOpen", false)
    /// Keep the saved Map for an instant launch. Off: nothing is saved, and what was saved is deleted.
    public static let keepSavedMap = Preference.bool("OortCleanKeepSavedMap", true)

    // Appearance
    /// 0 follows the system, 1 light, 2 dark.
    public static let appearance = Preference.choice("OortCleanAppearance", 0, of: [0, 1, 2])

    // Agents
    /// Whether `oortclean mcp` answers on this Mac. Off: every tool answers that the person turned it off.
    public static let agentsAnswer = Preference.bool("OortCleanAgentsAnswer", true)

    // oort
    /// "Show the offer of oort next to your own files" (SPEC section 7).
    public static let showOortOffer = Preference.bool("OortCleanShowOortOffer", true)

    // Menu bar (docs/MENU-BAR.md). The menu bar part reads these; it never writes them.
    /// "Show in the menu bar": registers the menu bar part as a login item. Off: it is unregistered.
    public static let menuBar = Preference.bool("OortCleanMenuBar", false)
    /// "Show the free space in the menu bar": text beside the icon, checked once a minute, set only when it changes.
    public static let menuBarFreeSpace = Preference.bool("OortCleanMenuBarFreeSpace", false)
    /// "Remind me when the disk is nearly full": one notification per fall below the threshold. Off by default.
    public static let lowDiskReminder = Preference.bool("OortCleanLowDiskReminder", false)
    /// The threshold in GB (decided by the builder 2026-12-05, revertible: 10 GB).
    public static let lowDiskGB = Preference.choice("OortCleanLowDiskGB", 10, of: lowDiskChoices)
    public static let lowDiskChoices = [5, 10, 20, 50]

    /// Every key, for the tests: no two preferences share one.
    public static let allKeys = [keepRemoved.key, junkTicks.key, askBeforeClean.key, largeMinMB.key, oldAfterDays.key,
                                 duplicatesMinMB.key, listHidden.key, scanAtOpen.key, keepSavedMap.key, appearance.key,
                                 agentsAnswer.key, showOortOffer.key, menuBar.key, menuBarFreeSpace.key,
                                 lowDiskReminder.key, lowDiskGB.key]
}

/// Which Junk rules a person may tick by default, and the report as the person's defaults tick it.
public enum JunkTickDefaults {
    /// Why a rule is never ticked by default, whatever the person chose: its items are the person's own files, which
    /// are removed only after their list was shown (SPEC promise 3), or the person's own data that does not come back
    /// (`Rule.ownData`, browser history). Nil for every other rule.
    public static func fixedReason(ruleId: String, ownData: Bool = false) -> String? {
        switch ruleId {
        case "own-files": return "Your own files are removed only after you selected them and saw their list."
        case "old-installers": return "Installers in Downloads are your own files, so they are never ticked until you tick them."
        default: return ownData ? "Your browser history does not come back, so it is never ticked until you tick it." : nil
        }
    }

    /// Whether a rule is ticked by default for this person.
    public static func ticks(ruleId: String, ruleDefault: Bool, overrides: [String: Bool], ownData: Bool = false) -> Bool {
        if fixedReason(ruleId: ruleId, ownData: ownData) != nil { return false }
        return overrides[ruleId] ?? ruleDefault
    }
}

extension JunkReport {
    /// The report with each rule ticked by the person's defaults. Blockers and cautions still keep an item unticked,
    /// as with the rule's own default. With no overrides the report is unchanged.
    public func withDefaultTicks(_ overrides: [String: Bool]) -> JunkReport {
        guard !overrides.isEmpty else { return self }
        var r = self
        for gi in r.groups.indices {
            let g = r.groups[gi]
            let own = g.ownData == true
            let want = JunkTickDefaults.ticks(ruleId: g.ruleId, ruleDefault: g.tickedByDefault, overrides: overrides, ownData: own)
            guard want != g.tickedByDefault || JunkTickDefaults.fixedReason(ruleId: g.ruleId, ownData: own) != nil else { continue }
            r.groups[gi].tickedByDefault = want
            for ii in r.groups[gi].items.indices {
                let i = r.groups[gi].items[ii]
                r.groups[gi].items[ii].ticked = want && i.blockers.isEmpty && i.cautions.isEmpty
            }
            if let c = r.groups[gi].command { r.groups[gi].command?.ticked = want && c.blockers.isEmpty }
            r.groups[gi].tickedAllocated = r.groups[gi].items.filter(\.ticked).reduce(0) { $0 + $1.allocated }
        }
        r.tickedAllocated = r.groups.reduce(0) { $0 + $1.tickedAllocated }
        return r
    }
}
