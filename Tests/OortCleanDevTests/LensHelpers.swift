// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

@testable import OortCleanUI

extension FilesModel {
    /// Opens Largest, or the view shown, and waits for its read: what a press on a segment does.
    func appear() async { await open(lens ?? .largest) }
}
