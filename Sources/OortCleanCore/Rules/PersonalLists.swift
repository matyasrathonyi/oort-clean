// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation

/// A person's own lists (SPEC section 3, rule 11).
///
/// - `keep`: files and folders oort clean never offers, never ticks and never removes, nor anything inside them, nor a
///   folder that holds one. A rule, an app's removal and the removal of the person's own files are all refused.
/// - `skip`: folders no scan enters. Their size is shown as not looked at, never guessed. A skipped folder is kept too:
///   what was not looked at is never removed.
/// - `released`: entries the person took off either list. Nothing under them is ticked by itself afterwards; the
///   person ticks it.
///
/// Paths are absolute. The lists live in the app's own preferences (`PersonalListsStore`); the command-line tool
/// reads them and cannot change them.
public struct PersonalLists: Codable, Sendable, Equatable {
    public static let schemaVersion = 1
    public private(set) var schemaVersion = PersonalLists.schemaVersion
    public private(set) var keep: [String] = []
    public private(set) var skip: [String] = []
    public private(set) var released: [String] = []

    public init() {}

    public init(keep: [String], skip: [String] = [], released: [String] = []) throws {
        for p in keep { try addKeep(p) }
        for p in skip { try addSkip(p) }
        for p in released { try Self.check(p); if !self.released.contains(p) { self.released.append(p) } }
    }

    public var isEmpty: Bool { keep.isEmpty && skip.isEmpty }

    // MARK: changes, by the app's Settings only

    public mutating func addKeep(_ path: String) throws {
        try Self.check(path)
        if !keep.contains(path) { keep.append(path) }
        released.removeAll { $0 == path }
    }

    public mutating func addSkip(_ path: String) throws {
        try Self.check(path)
        if !skip.contains(path) { skip.append(path) }
        released.removeAll { $0 == path }
    }

    /// Takes a path off the keep list. It is remembered as released, so nothing under it becomes ticked by itself.
    public mutating func removeKeep(_ path: String) {
        guard keep.contains(path) else { return }
        keep.removeAll { $0 == path }
        if !released.contains(path) { released.append(path) }
    }

    /// Takes a folder off the skip list. Remembered as released, like a keep entry.
    public mutating func removeSkip(_ path: String) {
        guard skip.contains(path) else { return }
        skip.removeAll { $0 == path }
        if !released.contains(path) { released.append(path) }
    }

    // MARK: questions

    /// The keep or skip entry that protects `path`: one that equals it, holds it, or lies inside it. Nil when none.
    /// Each entry is compared as written and as resolved, so a symlink on the way does not hide it.
    public func protecting(_ path: String) -> String? {
        for e in keep + skip where Self.overlaps(path, e) { return e }
        return nil
    }

    /// True when `path` is a skip folder or lies inside one.
    public func isSkipped(_ path: String) -> Bool {
        skip.contains { e in isSameOrUnder(path, e) || resolvedPath(e).map { isSameOrUnder(path, $0) } ?? false }
    }

    /// True when `path` equals, holds or lies inside an entry the person took off a list.
    public func isReleased(_ path: String) -> Bool { released.contains { Self.overlaps(path, $0) } }

    /// The skip folders in a scan's own terms: a scan of the data volume sees the home folder under its mount point.
    public func avoidPaths(scanRoot root: String) -> [String] {
        skip.map { root == "/" || $0.hasPrefix(root + "/") ? $0 : root + $0 }
    }

    static func overlaps(_ path: String, _ entry: String) -> Bool {
        if isSameOrUnder(path, entry) || isSameOrUnder(entry, path) { return true }
        if let r = resolvedPath(entry), r != entry, isSameOrUnder(path, r) || isSameOrUnder(r, path) { return true }
        return false
    }

    static func check(_ path: String) throws {
        guard let c = strictComponents(path) else { throw PersonalListsError.badEntry(path, "not a plain absolute path") }
        guard !c.isEmpty else { throw PersonalListsError.badEntry(path, "is the root folder") }
    }

    // MARK: stored form

    static let keys: Set<String> = ["schemaVersion", "keep", "skip", "released"]

    /// Reads the stored form. No data means empty lists. Anything else that does not parse, has an unknown key, a
    /// schema version other than 1, or an entry that is not a plain absolute path throws, and a caller with no lists
    /// removes nothing (fail closed).
    public static func decode(_ data: Data?) throws -> PersonalLists {
        guard let data else { return PersonalLists() }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PersonalListsError.unreadable("not a JSON object")
        }
        if let extra = Set(obj.keys).subtracting(keys).sorted().first { throw PersonalListsError.unreadable("unknown key \(extra)") }
        guard obj["schemaVersion"] as? Int == schemaVersion else { throw PersonalListsError.unreadable("schema version is not 1") }
        let raw: PersonalLists
        do { raw = try JSONDecoder().decode(PersonalLists.self, from: data) } catch {
            throw PersonalListsError.unreadable("does not parse")
        }
        return try PersonalLists(keep: raw.keep, skip: raw.skip, released: raw.released)
    }

    public func encoded() -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return (try? e.encode(self)) ?? Data()
    }
}

public enum PersonalListsError: Error, CustomStringConvertible, Equatable {
    case unreadable(String)
    case badEntry(String, String)
    public var description: String {
        switch self {
        case .unreadable(let why): return "Your keep and skip lists could not be read (\(why)), so nothing is removed."
        case .badEntry(let p, let why): return "A keep or skip entry \(why): \(p)"
        }
    }
}

/// Where the lists are kept: the app's own preferences, under one key.
public struct PersonalListsStore: Sendable {
    public static let defaultsKey = "OortCleanPersonalLists"
    /// The released app's preferences domain, read by the command-line tool.
    public static let appDomain = "com.oortdrive.clean"

    public var load: @Sendable () throws -> PersonalLists
    public var save: @Sendable (PersonalLists) throws -> Void

    public init(load: @escaping @Sendable () throws -> PersonalLists, save: @escaping @Sendable (PersonalLists) throws -> Void) {
        self.load = load; self.save = save
    }

    /// The preferences of this process's own app (`UserDefaults.standard`), or of the app with bundle id `domain`.
    /// A value under the key that is not data throws.
    public static func preferences(domain: String? = nil) -> PersonalListsStore {
        @Sendable func defaults() throws -> UserDefaults {
            guard let domain else { return .standard }
            guard let d = UserDefaults(suiteName: domain) else { throw PersonalListsError.unreadable("no preferences for \(domain)") }
            return d
        }
        return PersonalListsStore(
            load: { try decodeStored(try defaults().object(forKey: defaultsKey)) },
            save: { lists in
                try RealHomeGuard.check(RealHomeGuard.realHome + "/Library/Preferences")
                try defaults().set(lists.encoded(), forKey: defaultsKey)
            })
    }

    /// The value stored under the key: none means empty lists, anything but data throws.
    static func decodeStored(_ v: Any?) throws -> PersonalLists {
        guard let v else { return PersonalLists() }
        guard let data = v as? Data else { throw PersonalListsError.unreadable("the stored value is not data") }
        return try PersonalLists.decode(data)
    }

    /// Kept in memory. For tests and the dummy mode.
    public static func memory(_ initial: PersonalLists = PersonalLists()) -> PersonalListsStore {
        let box = MemoryBox(initial)
        return PersonalListsStore(load: { box.get() }, save: { box.set($0) })
    }

    /// Always fails to load. For tests of the fail-closed paths.
    public static let broken = PersonalListsStore(load: { throw PersonalListsError.unreadable("test") }, save: { _ in })
}

private final class MemoryBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: PersonalLists
    init(_ v: PersonalLists) { value = v }
    func get() -> PersonalLists { lock.lock(); defer { lock.unlock() }; return value }
    func set(_ v: PersonalLists) { lock.lock(); value = v; lock.unlock() }
}
