// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// A proposal an agent left: one quiet line in the sidebar, and a header on the review it opens. The agent's words
// are shown as quoted plain text, never as markup and never as a button's label; the client's name is shown as its
// own claim. The review's button is the same as for any clean, and only the person presses it.

import OortCleanCore
import SwiftUI

/// The quiet line: "An agent proposes cleaning 3.2 GB". Pressing it opens the review; "Not now" declines it.
struct ProposalLine: View {
    var app: AppModel

    var body: some View {
        // The proposal whose review is open is not on the line.
        let open = [app.junk.proposal?.id, app.files.proposal?.id].compactMap { $0 }
        let shown = app.proposals.waiting.filter { !open.contains($0.id) }
        if let p = shown.first {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Button { Task { await app.review(p) } } label: {
                    HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                        Image(systemName: "sparkles").font(.system(size: TypeStyle.bodySize)).foregroundStyle(Palette.secondaryText)
                            .frame(width: Size.icon)
                        Text(verbatim: Self.title(p, bytes: app.measured(p)))
                            .font(TypeStyle.body).foregroundStyle(Palette.text)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityHint("Opens its review. Nothing is removed until you press the button there.")
                HStack(spacing: Space.xs) {
                    Spacer().frame(width: Size.icon)
                    QuietButton(title: "Review") { Task { await app.review(p) } }
                    QuietButton(title: "Not now") { app.proposals.dismiss(p) }
                }
                if shown.count > 1 {
                    Text(verbatim: "\(shown.count - 1) more waiting")
                        .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                        .padding(.leading, Size.icon + Space.xs)
                }
            }
            .padding(.horizontal, Space.xs)
            .padding(.bottom, Space.s)
            .transition(.opacity)
        }
    }

    static func title(_ p: Proposal, bytes: Int64?) -> String {
        if let b = bytes, b > 0 { return "An agent proposes cleaning \(Format.bytes(b))" }
        return "An agent proposes cleaning \(Format.count(p.items.count, "item", "items"))"
    }
}

/// The header of a proposal's review: who says they sent it, and its note, quoted.
struct ProposalHeader: View {
    var proposal: ProposalShown

    var body: some View {
        Box(tone: Palette.box) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text("Proposed by an agent").font(TypeStyle.medium).foregroundStyle(Palette.text)
                Text(verbatim: "It calls itself \u{201C}\(proposal.clientName)\u{201D}. That name is its own claim. You choose what goes.")
                    .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if let n = proposal.note {
                    Text(verbatim: "\u{201C}\(n)\u{201D}")
                        .font(TypeStyle.body).italic().foregroundStyle(Palette.text)
                        .lineLimit(4).truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.disabled)
                }
                if !proposal.refused.isEmpty {
                    Text(verbatim: "\(Format.count(proposal.refused.count, "item it named is", "items it named are")) not in this list: oort clean's own read does not hold \(proposal.refused.count == 1 ? "it" : "them"), or \(proposal.refused.count == 1 ? "it" : "they") cannot go.")
                        .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, Space.xs)
        }
    }
}
