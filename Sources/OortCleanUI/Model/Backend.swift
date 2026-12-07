// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The two things the screens call that act over time: the removal engine and the Overview's session. The released app
// gives the core's own `RemovalEngine` and `OverviewSession`. The Dev build's dummy mode gives fakes that touch no
// disk (docs/DEV.md).

import Foundation
import OortCleanCore

/// What the screens ask of a removal engine. `RemovalEngine` is the only one in the released app.
public protocol CleanEngine: AnyObject, Sendable {
    func run(_ plan: CleanPlan, mode: RemovalMode) -> RemovalReport
    func cleanFolders() -> [String]
    func receipt(cleanFolder: String) throws -> Receipt
    func putBack(cleanFolder: String, only: Set<String>?, mode: RemovalMode) -> RemovalReport
    func freeNow(cleanFolder: String, mode: RemovalMode) -> RemovalReport
    /// A clean that frees its space at once: moved and checked, then deleted; what could not be deleted is put back
    /// (`RemovalEngine.runAndFree`).
    func runAndFree(_ plan: CleanPlan) -> RemovalReport
    /// Tries again the deletes of a clean that could not finish, and frees nothing held (`RemovalEngine.finishDeletes`).
    func finishDeletes(cleanFolder: String) -> RemovalReport
}

extension RemovalEngine: CleanEngine {}

/// What the Overview asks of its session. `OverviewSession` is the only one in the released app.
public protocol OverviewSource: AnyObject, Sendable {
    func updates(forceFullScan: Bool) -> AsyncStream<OverviewUpdate>
    func cancel()
}

extension OverviewSession: OverviewSource {}
