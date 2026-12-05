// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// What runs in the background, as a state of the Apps pane (no tab of its own, no card over the picture): one block
// per item, grouped by the app it belongs to with the app's icon, what removed apps left first. Pressing a block opens
// its page: what it is, who signed it, the app it belongs to, whether its program is still there, and why oort clean
// leaves it alone when it does. Read only: nothing here changes anything.

import AppKit
import OortCleanCore
import SwiftUI

/// The blocks, on the Apps stage.
struct BackgroundStage: View {
    var model: AppsModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let items = model.backgroundItems
        let left = model.background?.leftovers.count ?? 0
        Stage(title: "Apps", figure: model.background == nil ? StageFigure(text: " ", value: 0)
                : StageFigure(text: "\(items.count)", value: Double(items.count),
                              qualifier: items.count == 1 ? "item runs in the background" : "items run in the background"),
              sentence: sentence(count: items.count, left: left)) {
            VStack(alignment: .leading, spacing: Space.m) {
                if model.background == nil {
                    StageCalm(symbol: "clock.arrow.circlepath", line: "Reading what starts at login and runs in the background.")
                } else if items.isEmpty {
                    StageCalm(symbol: "checkmark", line: "Nothing starts at login or runs in the background, beyond macOS itself.")
                } else {
                    StageScroll(content: VStack(alignment: .leading, spacing: Space.l) {
                        ForEach(model.backgroundGroups) { g in BackgroundGroupView(model: model, group: g) }
                    })
                    let hovered = model.backgroundHovered.flatMap { p in items.first { $0.path == p } }
                    DetailLine(info: hovered.map(BackgroundBlock.detail), hint: "Point at one to see who made it")
                }
            }
        } quiet: {
            QuietButton(title: "Back") { withAnimation(Motion.reveal(reduceMotion: reduceMotion)) { model.closeBackground() } }
            if model.background != nil {
                QuietButton(title: "Look again") { Task { await model.readBackground() } }
            }
        } filled: {
            EmptyView()
        }
    }

    private func sentence(count: Int, left: Int) -> String {
        if model.background == nil { return "Read from the launch folders and from inside your apps. Nothing is asked." }
        if left > 0 {
            return "\(Format.count(left, "was", "were")) left by apps that are gone, shown first. Press one to see who made it."
        }
        return "By the app each belongs to. Press one to see who made it and why it runs."
    }
}

/// One section: its heading and count, then its blocks side by side, one app's blocks together.
struct BackgroundGroupView: View {
    var model: AppsModel
    var group: BackgroundGroup

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            SectionHeading(title: group.title) {
                Text("\(group.items.count)").font(TypeStyle.amount).foregroundStyle(Palette.secondaryText)
            }
            BlockColumns(least: BackgroundBlock.width, height: BackgroundBlock.height, spacing: Space.xs) {
                ForEach(group.items) { i in
                    BackgroundBlock(item: i, app: model.backgroundApp(i), action: { model.backgroundItemOpen = i.path },
                                    hovering: { inside in HoverTarget.update(&model.backgroundHovered, id: i.path, inside: inside) })
                }
            }
        }
    }
}

/// Blocks in even columns that fill the row: as many columns as fit at the least width, each block as wide as the
/// row allows, so a wide window has no empty band at the right.
struct BlockColumns: Layout {
    var least: CGFloat
    var height: CGFloat
    var spacing: CGFloat

    func columns(_ width: CGFloat) -> Int { max(1, Int((width + spacing) / (least + spacing))) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? (least * 3 + spacing * 2)
        let rows = (subviews.count + columns(w) - 1) / columns(w)
        return CGSize(width: w, height: rows == 0 ? 0 : CGFloat(rows) * height + CGFloat(rows - 1) * spacing)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let c = columns(bounds.width)
        let w = ((bounds.width - spacing * CGFloat(c - 1)) / CGFloat(c)).rounded(.down)
        for (i, v) in subviews.enumerated() {
            let x = bounds.minX + CGFloat(i % c) * (w + spacing), y = bounds.minY + CGFloat(i / c) * (height + spacing)
            v.place(at: CGPoint(x: x.rounded(), y: y.rounded()), proposal: ProposedViewSize(width: w, height: height))
        }
    }
}

/// One item as a block in the tile language: a continuous rounded block in the colour of what it is, its name and how
/// it runs. Left by a removed app: the colour of what can go. Left alone: the colour of what no app may touch.
struct BackgroundBlock: View {
    var item: BackgroundItem
    /// The installed app it belongs to, for its icon.
    var app: AppBundle? = nil
    var action: (() -> Void)?
    var hovering: ((Bool) -> Void)? = nil
    @Environment(\.stillHover) private var stillHover
    @Environment(\.appIcons) private var icons
    @State private var hover = false
    @FocusState private var focused: Bool
    @State private var feedback = PressFeedback()

    static let width: CGFloat = 232  // off-scale: an icon and a label of about 26 characters
    static let iconSide: CGFloat = 32 // off-scale: the app's icon inside a block
    static let height: CGFloat = 60  // off-scale: two lines and the block's inset

    enum Look { case leftover, leftAlone, plain }

    static func look(_ i: BackgroundItem) -> Look { i.leftover != nil ? .leftover : i.leaveAlone != nil ? .leftAlone : .plain }

    static let leftoverHex = (Category.mix(Category.canGo.0, toward: 0xFFFFFF, 0.8), Category.mix(Category.canGo.1, toward: 0x1E1E1E, 0.62))
    static let leftAloneHex = (Category.mix(Category.unseen.0, toward: 0xFFFFFF, 0.8), Category.mix(Category.unseen.1, toward: 0x1E1E1E, 0.62))

    static func fill(_ l: Look) -> Tone {
        switch l {
        case .leftover: Tone(leftoverHex.0, leftoverHex.1)
        case .leftAlone: Tone(leftAloneHex.0, leftAloneHex.1)
        case .plain: AppTile.fill
        }
    }

    static func label(_ l: Look) -> Tone {
        switch l {
        case .leftover: Tone(Category.label(on: leftoverHex.0), Category.label(on: leftoverHex.1))
        case .leftAlone: Tone(Category.label(on: leftAloneHex.0), Category.label(on: leftAloneHex.1))
        case .plain: AppTile.label
        }
    }

    var body: some View {
        let look = Self.look(item)
        let lit = action != nil && (hover || focused || feedback.peeking || (stillHover != nil && stillHover == item.path))
        let block = ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: AppTile.radius, style: .continuous).fill(Self.fill(look))
            HStack(alignment: .center, spacing: Space.xs) {
                if let app, let img = icons.icon(app) {
                    Image(nsImage: img).resizable().interpolation(.high).frame(width: Self.iconSide, height: Self.iconSide)
                } else {
                    Image(systemName: item.leftover != nil ? "app.dashed" : "gearshape")
                        .font(.system(size: TypeStyle.headingSize, weight: .medium)).opacity(0.7)
                        .frame(width: Self.iconSide, height: Self.iconSide)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.name).font(TypeStyle.medium).lineLimit(1).truncationMode(.middle)
                    Text(item.programState == .missing ? "Its program is gone" : item.how).font(TypeStyle.body).lineLimit(1)
                        .opacity(0.8)
                }
                Spacer(minLength: 0)
                if look == .leftAlone {
                    Image(systemName: "lock.fill").font(.system(size: TypeStyle.bodySize - 2, weight: .semibold)).opacity(0.7)
                        .frame(maxHeight: .infinity, alignment: .top).padding(.top, Space.s)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(Self.label(look))
            .padding(.horizontal, Space.s)
        }
        .frame(minWidth: Self.width, maxWidth: .infinity, minHeight: Self.height, maxHeight: Self.height)
        .blockHighlight(lit, radius: AppTile.radius, ink: Self.label(look))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.detail(item).accessibilityLabel)
        .accessibilityHint(Self.detail(item).accessibilityHelp)
        if let action {
            PressButton(feedback: feedback, target: .none, action: action) {
                block.contentShape(RoundedRectangle(cornerRadius: AppTile.radius, style: .continuous))
            }
            .focusEffectDisabled()
            .focused($focused)
            .onHover { hover = $0; hovering?($0) }
            .onChange(of: focused) { _, f in hovering?(f) }
            .onChange(of: feedback.peeking) { _, p in hovering?(p) }
            .onDisappear { hovering?(false) }
            .environment(\.pressFilmID, "background-\(item.path)")
        } else {
            block
        }
    }

    /// Who made it, in a few words: the signer, a macOS tool, or what is known.
    static func who(_ i: BackgroundItem) -> String {
        if let n = i.signer?.name { return n }
        if i.runsMacOSTool { return "runs a macOS tool" }
        switch i.programState {
        case .missing: return "program gone"
        case .present: return "not signed"
        case .notRead: return "program not read"
        case .notChecked, .none: return "signer unknown"
        }
    }

    /// What the detail line and VoiceOver say about a block.
    static func detail(_ i: BackgroundItem) -> DetailInfo {
        let look = look(i)
        let chip: Tone = switch look {
        case .leftover: Tone(Category.fill(.canGo, step: 0, dark: false), Category.fill(.canGo, step: 0, dark: true))
        case .leftAlone: Tone(Category.fill(.notVisible, step: 0, dark: false), Category.fill(.notVisible, step: 0, dark: true))
        case .plain: Tone(Category.fill(.apps, step: 0, dark: false), Category.fill(.apps, step: 0, dark: true))
        }
        let sentence = i.sameLabel ? BackgroundItem.sameLabelNote : i.leftover != nil ? "Left by an app that is gone."
            : i.leaveAlone != nil ? "oort clean leaves it alone." : i.whereFrom + "."
        let kind = i.appName.map { "\(i.how), \($0)" } ?? i.how
        return DetailInfo(id: i.path, name: i.name, kind: kind, sentence: sentence, size: who(i), chip: chip)
    }
}

/// One item's page, as a state of the pane: what it is, who signed it, the app it belongs to, its program, where it
/// is, and why oort clean leaves it alone.
struct BackgroundItemPage: View {
    var model: AppsModel
    var item: BackgroundItem
    @Environment(\.appIcons) private var icons

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            HStack(alignment: .center, spacing: Space.m) {
                if let a = model.apps.first(where: { $0.bundle.path == item.appPath })?.bundle, let img = icons.icon(a) {
                    Image(nsImage: img).resizable().frame(width: 64, height: 64) // off-scale: the app's icon at page size
                } else {
                    RoundedRectangle(cornerRadius: AppTile.radius, style: .continuous)
                        .fill(BackgroundBlock.fill(BackgroundBlock.look(item)))
                        .overlay(Image(systemName: item.leftover != nil ? "app.dashed" : "gearshape")
                            .font(.system(size: 26, weight: .medium)) // off-scale: the calm glyph's size
                            .foregroundStyle(BackgroundBlock.label(BackgroundBlock.look(item))))
                        .frame(width: 64, height: 64)
                }
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(item.name).font(TypeStyle.heading).foregroundStyle(Palette.text).lineLimit(2).truncationMode(.middle)
                    Text(item.how).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                }
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: Space.xxs) {
                if let l = item.leftover { Text(l).font(TypeStyle.body).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true) }
                if let why = item.leaveAlone {
                    Text("oort clean leaves it alone. \(why)").font(TypeStyle.body).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
                }
                if item.sameLabel {
                    Text(BackgroundItem.sameLabelNote).font(TypeStyle.body).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
                }
                Text(Self.whatToDo(item, offer: model.offer(item))).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if let m = model.backgroundMessage {
                    Text(m).font(TypeStyle.body).foregroundStyle(Palette.problem).fixedSize(horizontal: false, vertical: true)
                }
            }
            Box {
                VStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(Self.facts(item, home: model.home), id: \.0) { f in FactRow(label: f.0, value: f.1) }
                }
            }
        }
    }

    /// What its one button does, in one sentence.
    static func whatToDo(_ i: BackgroundItem, offer: BackgroundOffer) -> String {
        switch offer {
        case .turnOff: return "Turn off stops it now and keeps it from starting at login. You can turn it on again here."
        case .turnOn: return "It is turned off. Turn on lets it start again at your next login."
        case .remove:
            if i.sameLabel { return "Remove takes away only its plist and leaves the other item running. You see the exact list first." }
            return "Remove stops it and removes its plist. You see the exact list first."
        case .openLoginItems:
            if i.sameLabel && i.leaveAlone == nil && i.kind == .yourAgent { return "oort clean does not turn it off, since that could turn off the other one. Login Items & Extensions in System Settings shows both." }
            if i.insideApp { return "It runs only after the app turns it on. The app's own settings, or Login Items & Extensions in System Settings, turn it off." }
            if i.leaveAlone == nil && (i.kind == .everyUserAgent || i.kind == .daemon) {
                return "It is installed for every user, so changing it needs an administrator. oort clean leaves that to Login Items & Extensions in System Settings."
            }
            return "Login Items & Extensions in System Settings shows what is allowed to run in the background, and turns it off."
        }
    }

    static func facts(_ i: BackgroundItem, home: String) -> [(String, String)] {
        var f: [(String, String)] = []
        let signed: String = {
            if let s = i.signer {
                var w = s.name ?? "A developer"
                if let t = s.teamId { w += ", team \(t)" }
                return w
            }
            if i.runsMacOSTool { return "It runs a macOS tool with what its plist gives it." }
            switch i.programState {
            case .present: return "No developer signature"
            case .missing: return "Not known: its program is gone"
            case .notRead: return "Not known: its program is in a place oort clean does not read"
            case .notChecked, .none: return "Not known: the program was not read"
            }
        }()
        f.append(("Signed by", signed))
        if let n = i.appName { f.append(("Belongs to", "\(n). \(i.belongsBecause ?? "")")) }
        else { f.append(("Belongs to", i.associated.isEmpty ? "No installed app names it." : "It names \(i.associated.joined(separator: ", ")), not installed here.")) }
        if let p = i.program {
            let state: String = switch i.programState {
            case .present: "On this Mac"
            case .missing: "No longer on this Mac"
            case .notChecked: "Not looked at"
            case .notRead: "In a place oort clean does not read"
            case .none: ""
            }
            f.append(("Program", "\(Format.path(p, home: home)). \(state)"))
        }
        if let r = i.runs { f.append(("Runs", r)) }
        f.append(("Where", "\(i.whereFrom). \(Format.path(i.path, home: home))"))
        if let l = i.label, l != i.name { f.append(("Label", l)) }
        return f
    }
}

/// A fact on an item's page: its name at the left, the words at the right.
struct FactRow: View {
    var label: String
    var value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            Text(label).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                .frame(width: 96, alignment: .leading) // off-scale: the facts' name column
            Text(value).font(TypeStyle.body).foregroundStyle(Palette.text)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// An item page's buttons, anchored at the bottom of the page: Back, Show in Finder, and its one action.
struct BackgroundItemButtons: View {
    var model: AppsModel
    var item: BackgroundItem

    static func title(_ o: BackgroundOffer) -> String {
        switch o {
        case .turnOff: "Turn off"
        case .turnOn: "Turn on"
        case .remove: "Remove"
        case .openLoginItems: "Open Login Items"
        }
    }

    var body: some View {
        QuietButton(title: "Back") { model.backgroundItemOpen = nil }
        QuietButton(title: "Show in Finder") { model.services.reveal(item.path) }
        Spacer()
        FilledButton(title: Self.title(model.offer(item)), enabled: !model.backgroundActing) { Task { await model.act(item) } }
    }
}
