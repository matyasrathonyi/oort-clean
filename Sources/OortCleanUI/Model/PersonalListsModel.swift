// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation
import Observation
import OortCleanCore

/// The person's keep and skip lists in Settings (SPEC section 3, rule 11). Adding and removing are the only changes;
/// removing an entry ticks nothing: it is remembered as released, and what lies under it waits for the person's tick.
@MainActor @Observable
public final class PersonalListsModel {
    public private(set) var lists = PersonalLists()
    /// Set when the stored lists could not be read or written. Then nothing is removed anywhere until they can.
    public private(set) var problem: String?
    let store: PersonalListsStore
    let home: String
    /// Called after each saved change, with true when the skip list changed, so the open tabs follow at once.
    @ObservationIgnored public var onChange: (@MainActor (_ skipChanged: Bool) -> Void)?

    public init(store: PersonalListsStore, home: String) {
        self.store = store
        self.home = home
        reload()
    }

    public func reload() {
        do { lists = try store.load(); problem = nil } catch { problem = "\(error)" }
    }

    public func addKeep(_ path: String) { change { try $0.addKeep(Self.resolved(path)) } }
    public func addSkip(_ path: String) { change { try $0.addSkip(Self.resolved(path)) } }
    public func removeKeep(_ path: String) { change { $0.removeKeep(path) } }
    public func removeSkip(_ path: String) { change { $0.removeSkip(path) } }

    /// A path as the person reads it: `~` for the home folder.
    public func display(_ path: String) -> String {
        path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    private func change(_ f: (inout PersonalLists) throws -> Void) {
        // Never change lists that could not be read: saving would drop what the person had.
        guard problem == nil else { return }
        var l = lists
        do {
            try f(&l)
            try store.save(l)
            let skipChanged = l.skip != lists.skip
            lists = l
            onChange?(skipChanged)
        } catch { problem = "\(error)" }
    }

    /// The open panel gives real paths; resolving again keeps a symlink from standing in for its target.
    static func resolved(_ path: String) -> String {
        guard let r = realpath(path, nil) else { return path }
        defer { free(r) }
        return String(cString: r)
    }
}
