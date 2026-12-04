// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import OortCleanCore
import SwiftUI

/// The steps of a clean, over the page: the exact list before removal, what a clean did with the question of SPEC
/// rule 8, and what freeing the space gave back.
struct JunkModal: View {
    @Bindable var model: JunkModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if case .freed(let o) = model.step {
            // The freeing moment does not dim the page: the page stays in view and usable around it.
            FreedMoment(outcome: o, still: live ? nil : 1) { Task { await model.done() } }
                .frame(width: 520) // off-scale: the card's width
                .background(Palette.lifted, in: RoundedRectangle(cornerRadius: Radius.box, style: .continuous))
                .shadow(color: .black.opacity(0.18), radius: Space.l, y: Space.xs) // off-scale: a shadow
                .padding(.top, Size.titleBar + Space.l)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .transition(.opacity.combined(with: .offset(y: -Space.xs)).animation(Motion.curve(Motion.glide)))
        } else if model.step != .none {
            ZStack {
                Rectangle().fill(Color.black.opacity(scheme == .dark ? 0.45 : 0.2)).ignoresSafeArea() // off-scale: an opacity
                card
                    .frame(width: 520) // off-scale: the card's width
                    .background(Palette.lifted, in: RoundedRectangle(cornerRadius: Radius.box, style: .continuous))
                    .shadow(color: .black.opacity(0.2), radius: Space.l, y: Space.xs) // off-scale: a shadow
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.opacity.animation(Motion.curve(Motion.fade)))
        }
    }

    @ViewBuilder private var card: some View {
        switch model.step {
        case .none: EmptyView()
        case .confirming(let plan): confirm(plan)
        case .cleaning: working("Moving the items")
        case .freeing: working("Freeing the space")
        case .cleaned(let o): cleaned(o)
        case .freed(let o): freed(o)
        case .failed(let why):
            frame(title: "Something went wrong") {
                Text(why).font(TypeStyle.body).fixedSize(horizontal: false, vertical: true)
            } buttons: {
                FilledButton(title: "Done") { Task { await model.done() } }
            }
        }
    }

    private func frame<Content: View, Buttons: View>(title: String, @ViewBuilder content: () -> Content,
                                                     @ViewBuilder buttons: () -> Buttons) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text(title).font(TypeStyle.figure).foregroundStyle(Palette.text)
            content()
            HStack(spacing: Space.xs) {
                Spacer()
                buttons()
            }
        }
        .padding(Space.l)
    }

    private func working(_ title: String) -> some View {
        frame(title: title) {
            Text("This takes a moment.").font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
        } buttons: { EmptyView() }
    }

    private func list<Rows: View>(@ViewBuilder _ rows: () -> Rows) -> some View {
        Box(tone: Palette.inset) {
            VStack(alignment: .leading, spacing: 0) { rows() }
        }
    }

    // MARK: before

    private func confirm(_ plan: CleanPlan) -> some View {
        let bytes = model.bytes(of: plan)
        return frame(title: "Clean \(Format.bytes(bytes))") {
            Text("These items move to Recently removed. They can be put back until the space is freed.")
                .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            scrollable {
                list {
                    ForEach(Array(plan.items.enumerated()), id: \.offset) { _, i in
                        ItemRow(title: Format.name(i.path), detail: Format.folder(i.path, home: model.home)) {
                            EmptyView()
                        } trailing: {
                            Text(Format.bytes(i.privateBytes ?? i.allocated)).font(TypeStyle.amount)
                        }
                    }
                    ForEach(Array(plan.commands.enumerated()), id: \.offset) { _, c in
                        ItemRow(title: "Runs \(Format.name(c.executable)) \(c.arguments.joined(separator: " "))",
                                detail: "Cannot be put back") { EmptyView() } trailing: { EmptyView() }
                    }
                }
            }
        } buttons: {
            QuietButton(title: "Cancel") { model.cancel() }
            FilledButton(title: "Clean \(Format.bytes(bytes))") { Task { await model.confirmClean() } }
        }
    }

    @Environment(\.live) private var live

    @ViewBuilder private func scrollable<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        if live {
            ScrollView { c() }.frame(maxHeight: 300) // off-scale: the list's tallest
        } else {
            c()
        }
    }

    // MARK: after

    private func cleaned(_ o: CleanOutcome) -> some View {
        frame(title: o.moved.isEmpty ? "Nothing was moved" : "Moved \(Format.bytes(o.movedBytes))") {
            VStack(alignment: .leading, spacing: Space.xs) {
                if !o.moved.isEmpty {
                    Text("\(Format.count(o.moved.count, "item", "items")) moved to Recently removed.")
                        .font(TypeStyle.body)
                    Text("The disk gained \(Format.bytes(o.gained ?? 0)) so far. Held items still take their space until it is freed.")
                        .font(TypeStyle.body).monospacedDigit().foregroundStyle(Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !o.notMoved.isEmpty {
                    Text("\(Format.count(o.notMoved.count, "item was", "items were")) not moved:").font(TypeStyle.body)
                    scrollable {
                        list {
                            ForEach(Array(o.notMoved.enumerated()), id: \.offset) { _, i in
                                ItemRow(title: Format.name(i.path), detail: i.reasons.first.map(JunkModel.text),
                                        detailTone: Palette.problem) { EmptyView() } trailing: { EmptyView() }
                            }
                        }
                    }
                }
                ForEach(Array(o.commands.enumerated()), id: \.offset) { _, c in
                    Text("\(Format.name(c.executable)) \(c.arguments.joined(separator: " ")): \(commandText(c))")
                        .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                }
                if !o.moved.isEmpty {
                    Text("Keep these for 7 days, or free the space now?").font(TypeStyle.emphasis)
                        .padding(.top, Space.xs)
                }
            }
        } buttons: {
            if o.moved.isEmpty {
                FilledButton(title: "Done") { Task { await model.done() } }
            } else {
                QuietButton(title: "Free the space now") { Task { await model.freeNowAfterClean() } }
                FilledButton(title: "Keep for 7 days") { Task { await model.keep() } }
            }
        }
    }

    private func commandText(_ c: CommandOutcome) -> String {
        switch c.status {
        case .ran: "ran"
        case .failed: c.reasons.first.map(JunkModel.text) ?? "failed"
        default: c.reasons.first.map(JunkModel.text) ?? "did not run"
        }
    }

    private func freed(_ o: FreeOutcome) -> some View {
        frame(title: "Freed \(Format.bytes(o.gained ?? 0))") {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("The disk gained \(Format.bytes(o.gained ?? 0)). \(Format.count(o.freedItems, "item was", "items were")) deleted for good.")
                    .font(TypeStyle.body).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                if let g = o.gained, differs(g, o.expected) {
                    Text("The list said \(Format.bytes(o.expected)). The disk reports its free space with a delay, and shares blocks between files.")
                        .font(TypeStyle.body).monospacedDigit().foregroundStyle(Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !o.failed.isEmpty {
                    Text("\(Format.count(o.failed.count, "item was", "items were")) not freed and stay held.")
                        .font(TypeStyle.body).foregroundStyle(Palette.problem)
                }
            }
        } buttons: {
            FilledButton(title: "Done") { Task { await model.done() } }
        }
    }

    /// More than 1 percent apart, or more than 1 MB.
    private func differs(_ a: Int64, _ b: Int64) -> Bool {
        let d = abs(a - b)
        return d > 1_000_000 && Double(d) > 0.01 * Double(max(a, b))
    }
}
