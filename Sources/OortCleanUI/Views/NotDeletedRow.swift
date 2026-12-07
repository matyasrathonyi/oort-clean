// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import SwiftUI

/// An item in Recently removed whose delete began and could not finish (SPEC section 3 rule 8): the shared one-line row
/// with the attention mark, its size and "Free now", which tries its clean's unfinished deletes again and frees nothing
/// held. It cannot be put back, so it has no "Put back".
struct NotDeletedRow: View {
    var entry: HeldClean.Entry
    var home: String
    var appURL: (String) -> URL?
    /// The amount column's width, where the list sets one.
    var amountWidth: CGFloat? = nil
    var free: () -> Void

    static let line = "Could not finish deleting. It cannot be put back."

    var body: some View {
        let name = ReadableName.of(entry.originalPath, appURL: appURL)
        ItemRow(title: name.name, detail: Self.line, detailIsSentence: true, place: Format.path(entry.originalPath, home: home)) {
            Icon(.attention, size: TypeStyle.bodySize).foregroundStyle(Palette.problem).frame(width: Size.icon)
                .accessibilityHidden(true)
        } trailing: {
            Text(Format.bytes(entry.allocated)).font(TypeStyle.amount)
                .frame(minWidth: amountWidth, alignment: .trailing)
            QuietButton(title: "Free now", action: free)
        }
    }
}
