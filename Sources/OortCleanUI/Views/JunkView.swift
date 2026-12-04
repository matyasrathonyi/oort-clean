// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import OortCleanCore
import SwiftUI

// Simple first, control on request (docs/DESIGN.md section 7): the page opens with what can go, one sentence, a few
// tiles with size bars and the Clean button. "Review" reveals every item with its tick and its reason, the tools'
// own cleanups, Recently removed and "Scan again", in the same pane.
struct JunkView: View {
    @Bindable var model: JunkModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showAll: Set<String> = []
    @State private var openHeld: Set<String> = []
    static let tileBar: CGFloat = 200 // off-scale: a tile's bar at the largest group's size

    var body: some View {
        let pane = CleanPaneState(model.step)
        Page(title: "Junk") {
            if !pane.isActive {
                if model.detail {
                    QuietButton(title: "Scan again", enabled: model.phase != .scanning) { Task { await model.scan() } }
                }
                QuietButton(title: model.detail ? "Hide" : "Review") {
                    withAnimation(Motion.reveal(reduceMotion: reduceMotion)) { model.detail.toggle() }
                }
            }
        } content: {
            // A clean's review and result are states of this page, in place of the list.
            switch pane {
            case .review(let plan): CleanReview(model: model, plan: plan)
            case .result(let step): CleanResult(model: model, step: step, capacity: nil)
            case .none: list
            }
        }
        // After a clean, the rows that went leave and the rest close up; the totals roll to the new figures.
        .animation(Motion.curve(Motion.glide), value: model.found)
        .animation(Motion.curve(Motion.glide), value: model.held.map(\.id))
    }

    @ViewBuilder private var list: some View {
            switch model.phase {
            case .idle, .scanning:
                Box {
                    Text("Reading the rules' folders").font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                        .frame(minHeight: Size.textRow)
                }
            case .failed(let why):
                Box {
                    Text("The rules could not run. Nothing will be removed. \(why)").font(TypeStyle.body)
                        .frame(minHeight: Size.textRow)
                }
            case .ready:
                summary
                if model.detail {
                    ForEach(model.sections, id: \.name) { s in section(s.name, s.groups).transition(.leaving) }
                } else {
                    tiles.transition(.opacity)
                }
            }
            if model.detail && (!model.held.isEmpty || !model.freedAtLaunch.isEmpty) { recentlyRemoved.transition(.opacity) }
    }

    /// The largest group's size, so each group's bar is to the same scale.
    private var largestGroup: Int64 { model.report?.groups.map(model.foundBytes).max() ?? 0 }

    // MARK: summary

    /// The one figure, the same in both levels: what the ticked items give back.
    private var summary: some View {
        Box {
            HStack(alignment: .center, spacing: Space.m) {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                        Text(Format.bytes(model.total)).font(TypeStyle.figure)
                            .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(model.total)))
                            .animation(Motion.curve(Motion.roll), value: model.total)
                        Text(model.detail ? "chosen of \(Format.bytes(model.found)) found" : "can go").font(TypeStyle.amount)
                            .foregroundStyle(Palette.secondaryText)
                    }
                    Text(model.detail ? summaryLine : simpleLine).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                }
                Spacer(minLength: Space.m)
                FilledButton(title: model.total > 0 ? "Clean \(Format.bytes(model.total))" : "Clean", enabled: model.canClean) {
                    model.askToClean()
                }
            }
        }
    }

    private var simpleLine: String {
        model.found == 0 ? "Nothing the rules name was found." : "Only what rebuilds by itself is ticked."
    }

    /// A few tiles, one per group of rules, each with what goes and a size bar to the scale of the largest. Their
    /// figures add up to the one above.
    private var tiles: some View {
        let t = model.tiles()
        let largest = t.map(\.found).max() ?? 0
        return HStack(alignment: .top, spacing: Space.s) {
            ForEach(t, id: \.name) { tile in
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(tile.name).font(TypeStyle.body).foregroundStyle(Palette.secondaryText).lineLimit(1)
                    Text(Format.bytes(tile.chosen)).font(TypeStyle.emphasis).monospacedDigit()
                        .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(tile.chosen)))
                    GroupBar(found: tile.found, chosen: tile.chosen, largest: largest, length: Self.tileBar)
                        .padding(.top, Space.xxs)
                }
                .padding(Space.s)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.box, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var summaryLine: String {
        var s = model.found == 0 ? "Nothing the rules name was found." : "Only what rebuilds by itself is ticked."
        let tools = model.tickedCommands.count
        if tools > 0 { s += tools == 1 ? " 1 tool also runs its own cleanup." : " \(tools) tools also run their own cleanup." }
        return s
    }

    // MARK: groups

    private func section(_ name: String, _ groups: [JunkGroup]) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionHeading(title: name) {
                if groups.contains(where: { !$0.items.isEmpty }) {
                    Text(Format.bytes(groups.reduce(0) { $0 + model.foundBytes($1) })).font(TypeStyle.amount)
                        .foregroundStyle(Palette.secondaryText)
                }
            }
            Box {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    ForEach(groups, id: \.ruleId) { g in rule(g).transition(.leaving) }
                }
            }
        }
    }

    private func tickState(_ g: JunkGroup) -> CheckBox.State {
        switch model.groupTick(g) {
        case .none: .off
        case .some: .mixed
        case .all: .on
        }
    }

    private func rule(_ g: JunkGroup) -> some View {
        let open = model.expanded.contains(g.ruleId)
        let selectable = g.items.contains(where: model.canTick) || g.command?.blockers.isEmpty == true
        let count = model.needsAccess(g) ? "Needs Full Disk Access to look here"
            : g.command != nil && g.items.isEmpty ? "Runs its own tool" : Format.count(g.items.count, "item", "items")
        return VStack(alignment: .leading, spacing: Space.xxs) {
            HStack(spacing: Space.xs) {
                CheckBox(state: tickState(g), enabled: selectable) { model.toggleGroup(g) }
                Button { withAnimation(Motion.curve(Motion.fade)) { model.toggleExpanded(g) } } label: {
                    HStack(spacing: Space.xs) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(g.title).font(TypeStyle.medium).foregroundStyle(Palette.text)
                            Text(ruleDetail(g, count)).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                                .monospacedDigit().lineLimit(1)
                        }
                        Spacer(minLength: Space.m)
                        if model.needsAccess(g) {
                            EmptyView()
                        } else if g.command != nil && g.items.isEmpty {
                            Text(g.command?.folderBytes.map { "folder \(Format.bytes($0))" } ?? "").font(TypeStyle.amount)
                                .foregroundStyle(Palette.secondaryText)
                        } else {
                            GroupBar(found: model.foundBytes(g), chosen: model.tickedBytes(g), largest: largestGroup)
                            Text(Format.bytes(model.foundBytes(g))).font(TypeStyle.amount)
                                .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(model.foundBytes(g))))
                                // A fixed column, so every bar starts at the same place and nothing moves when a figure changes width.
                                .frame(minWidth: GroupBar.amountWidth, alignment: .trailing)
                        }
                        Image(systemName: "chevron.right")
                            .font(.system(size: TypeStyle.bodySize - 2, weight: .semibold))
                            .foregroundStyle(Palette.secondaryText)
                            .rotationEffect(.degrees(open ? 90 : 0))
                            .frame(width: Size.check)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .frame(minHeight: Size.row + Space.xs)
            if open { items(g) }
        }
    }

    private func ruleDetail(_ g: JunkGroup, _ count: String) -> String {
        let chosen = model.tickedBytes(g)
        if chosen > 0 { return "\(count), \(Format.bytes(chosen)) chosen" }
        return count
    }

    private func items(_ g: JunkGroup) -> some View {
        let limit = 12
        let list = showAll.contains(g.ruleId) ? g.items : Array(g.items.prefix(limit))
        return VStack(alignment: .leading, spacing: 0) {
            Text(g.whyItRebuilds).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, Space.xs)
            ForEach(list, id: \.path) { i in
                let reason = model.reason(i)
                ItemRow(title: Format.name(i.path),
                        detail: reason ?? Format.folder(i.path, home: model.home),
                        detailTone: Palette.secondaryText) {
                    CheckBox(state: model.isTicked(i) ? .on : .off, enabled: model.canTick(i)) { model.toggle(i) }
                } trailing: {
                    Text(Format.bytes(model.frees(i))).font(TypeStyle.amount)
                        .foregroundStyle(model.canTick(i) ? Palette.text : Palette.secondaryText)
                }
                .transition(.leaving)
            }
            if let c = g.command {
                ItemRow(title: "Runs \(Format.name(c.executable)) \(c.arguments.joined(separator: " "))",
                        detail: c.blockers.first.map(JunkModel.text) ?? "The tool decides what goes. It cannot be put back.") {
                    CheckBox(state: model.tickedCommands.contains(g.ruleId) ? .on : .off, enabled: c.blockers.isEmpty) {
                        model.toggleGroupCommand(g)
                    }
                } trailing: {
                    Text(c.folderBytes.map { "folder \(Format.bytes($0))" } ?? "").font(TypeStyle.amount)
                        .foregroundStyle(Palette.secondaryText)
                }
            }
            if g.items.count > limit {
                HStack {
                    QuietButton(title: showAll.contains(g.ruleId) ? "Show fewer" : "Show all \(g.items.count)") {
                        if showAll.contains(g.ruleId) { showAll.remove(g.ruleId) } else { showAll.insert(g.ruleId) }
                    }
                    Spacer()
                }
                .padding(.top, Space.xs)
            }
        }
        .padding(.leading, Space.l)
        .padding(.bottom, Space.xs)
    }

    // MARK: recently removed

    private var recentlyRemoved: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionHeading(title: "Recently removed") {
                Text(Format.bytes(model.held.reduce(0) { $0 + $1.bytes })).font(TypeStyle.amount)
                    .foregroundStyle(Palette.secondaryText)
            }
            Box {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    if !model.freedAtLaunch.isEmpty {
                        Text("\(Format.count(model.freedAtLaunch.count, "clean", "cleans")) past 7 days freed at launch.")
                            .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                            .frame(minHeight: Size.textRow)
                    }
                    ForEach(model.held) { h in held(h) }
                }
            }
        }
    }

    private func held(_ h: HeldClean) -> some View {
        let open = openHeld.contains(h.id)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.xs) {
                Button {
                    withAnimation(Motion.curve(Motion.fade)) { if open { openHeld.remove(h.id) } else { openHeld.insert(h.id) } }
                } label: {
                    HStack(spacing: Space.xs) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: TypeStyle.bodySize - 2, weight: .semibold))
                            .foregroundStyle(Palette.secondaryText)
                            .rotationEffect(.degrees(open ? 90 : 0))
                            .frame(width: Size.icon)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(Format.date(h.createdAt)).font(TypeStyle.medium).monospacedDigit()
                            Text("\(Format.count(h.entries.count, "item", "items")), \(Format.bytes(h.bytes)). Kept until \(Format.day(h.keepUntil))")
                                .font(TypeStyle.body).monospacedDigit().foregroundStyle(Palette.secondaryText)
                        }
                        Spacer(minLength: Space.m)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                QuietButton(title: "Put back") { Task { await model.putBack(h) } }
                QuietButton(title: "Free now") { Task { await model.freeNow(h.folder) } }
            }
            .frame(minHeight: Size.row + Space.xs)
            if open {
                ForEach(h.entries) { e in
                    ItemRow(title: Format.name(e.originalPath), detail: Format.folder(e.originalPath, home: model.home)) {
                        Color.clear.frame(width: Size.icon, height: Size.icon)
                    } trailing: {
                        Text(Format.bytes(e.allocated)).font(TypeStyle.amount)
                        QuietButton(title: "Put back") { Task { await model.putBack(h, only: e) } }
                    }
                }
                .padding(.leading, Space.l)
            }
        }
    }
}

/// A group's size as a thin bar, to the scale of the largest group: the can-go colour for what is chosen, a lighter
/// step of it for the rest.
struct GroupBar: View {
    var found: Int64
    var chosen: Int64
    var largest: Int64
    /// The bar's length at the largest group's size. The tiles of the simple page give their own.
    var length: CGFloat = GroupBar.width
    static let width: CGFloat = 96 // off-scale: the bar's length
    static let amountWidth: CGFloat = 72 // off-scale: the amount column

    var body: some View {
        let inner = length
        let f = largest > 0 ? inner * CGFloat(Double(found) / Double(largest)) : 0
        let c = found > 0 ? f * CGFloat(Double(min(chosen, found)) / Double(found)) : 0
        return ZStack(alignment: .leading) {
            Capsule().fill(Palette.track)
            Capsule().fill(MapTones.swatch(.held)).frame(width: max(f, f > 0 ? Size.thinBar : 0))
            Capsule().fill(MapTones.swatch(.canGo)).frame(width: max(c, c > 0 ? Size.thinBar : 0))
        }
        .frame(width: inner, height: Size.thinBar)
        .animation(Motion.curve(Motion.glide), value: chosen)
        .animation(Motion.curve(Motion.glide), value: found)
        .accessibilityHidden(true)
    }
}

/// A row that a clean removed: it takes on the can-go colour as it fades out. Only opacity changes.
struct LeavingTint: ViewModifier {
    var gone: Bool
    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
                    .fill(MapTones.swatch(.canGo))
                    .opacity(gone ? 0.35 : 0)
                    .allowsHitTesting(false)
            }
            .opacity(gone ? 0 : 1)
    }
}

extension AnyTransition {
    static var leaving: AnyTransition { .modifier(active: LeavingTint(gone: true), identity: LeavingTint(gone: false)) }
}
