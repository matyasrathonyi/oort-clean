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
    /// The released app's preferences domain.
    public static let appDomain = "com.oortdrive.clean"

    // Cleaning
    /// "Keep removed things for 7 days" (SPEC rule 8). Off: a clean frees the space at once.
    public static let keepRemoved = Preference.bool("OortCleanKeepRemoved", false)

    // oort
    /// "Show the offer of oort next to your own files" (SPEC section 7).
    public static let showOortOffer = Preference.bool("OortCleanShowOortOffer", true)
}
