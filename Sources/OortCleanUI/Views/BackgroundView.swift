// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// What runs in the background, as a state of the Apps pane (no tab of its own, no card over the picture): one block
// per item, grouped by the app it belongs to with the app's icon, what removed apps left first. Pressing a block opens
// its page on the same stage: the app's icon and name, three marks (how it runs, its program, who signed it), why oort
// clean leaves it alone when it does, and its raw paths on one quiet line. Reading changes nothing; the page's one
// action is the model's (AppsModel.act).

import AppKit
import OortCleanCore
import SwiftUI

/// The blocks, on the Apps stage.
struct BackgroundStage: View {
    var model: AppsModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let items = model.backgroundItems
        Stage(title: "Apps", figure: model.background == nil ? StageFigure(text: " ", value: 0)
                : StageFigure(text: "\(items.count)", value: Double(items.count),
                              qualifier: items.count == 1 ? "item runs in the background" : "items run in the background"),
              sentence: nil) {
            VStack(alignment: .leading, spacing: Space.m) {
                if model.background == nil {
                    StageCalm(symbol: .clock, line: "Reading what starts at login and runs in the background.")
                } else if items.isEmpty {
                    StageCalm(symbol: .check, line: "Nothing starts at login or runs in the background, beyond macOS itself.")
                } else {
                    StageScroll(content: VStack(alignment: .leading, spacing: Space.l) {
                        ForEach(model.backgroundGroups) { g in BackgroundGroupView(model: model, group: g) }
                    })
                    let hovered = model.backgroundHovered.flatMap { p in items.first { $0.path == p } }
                    // The row stays while the blocks are there, so nothing moves; at rest it is empty.
                    DetailLine(info: hovered.map { BackgroundBlock.detail($0, app: model.backgroundApp($0)) }, hint: nil)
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
}

/// One section: its heading and count, then its blocks side by side, one app's blocks together.
struct BackgroundGroupView: View {
    var model: AppsModel
    var group: BackgroundGroup

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            // The blocks carry their words on their own fill: the heading and its count line up with their edges.
            SectionHeading(title: group.title, inset: 0) {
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
            // The icon stands for the name and what it is: centred on the two lines' ink. The lock of an item left
            // alone is a mark on the name's line.
            MarkBlock(face: .medium, spacing: Space.xs) {
                if let app, let img = icons.icon(app) {
                    Image(nsImage: img).resizable().interpolation(.high).frame(width: Self.iconSide, height: Self.iconSide)
                } else {
                    MarkGlyph(icon: item.leftover != nil ? .appMissing : .system, face: .heading, tone: nil).opacity(0.7)
                        .frame(width: Self.iconSide, height: Self.iconSide)
                }
            } words: {
                VStack(alignment: .leading, spacing: 0) {
                    TextLine(face: .medium, spacing: Space.xs) {
                        Text(item.shownName).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                        if look == .leftAlone {
                            MarkGlyph(icon: .encrypted, face: TextFace.medium.chevron, tone: nil).opacity(0.7)
                                .markBeside(.medium)
                                .accessibilityHidden(true)
                        }
                    }
                    Text(item.programState == .missing ? "Its program is gone" : item.how).font(TypeStyle.body).lineLimit(1)
                        .opacity(0.8)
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

    /// Who made it, in a few words, as the item page's Signed tile says it: the signer, a macOS tool, or what is
    /// known. It ends the detail line where an app's size would, so it starts with a capital like a name.
    static func who(_ i: BackgroundItem) -> String {
        if let n = i.signer?.name { return n }
        if i.runsMacOSTool { return "A macOS tool" }
        switch i.programState {
        case .missing: return "Program gone"
        case .present: return "Not signed"
        case .notRead: return "Program not read"
        case .notChecked, .none: return "Signer not known"
        }
    }

    /// What the detail line and VoiceOver say about a block.
    /// `app`: the installed app it belongs to; the line shows its icon where the block does, else the chip.
    static func detail(_ i: BackgroundItem, app: AppBundle? = nil) -> DetailInfo {
        let look = look(i)
        let chip: Tone = switch look {
        case .leftover: Tone(Category.fill(.canGo, step: 0, dark: false), Category.fill(.canGo, step: 0, dark: true))
        case .leftAlone: Tone(Category.fill(.notVisible, step: 0, dark: false), Category.fill(.notVisible, step: 0, dark: true))
        case .plain: Tone(Category.fill(.apps, step: 0, dark: false), Category.fill(.apps, step: 0, dark: true))
        }
        let sentence = i.sameLabel ? BackgroundItem.sameLabelNote : i.leftover != nil ? "Left by an app that is gone."
            : i.leaveAlone != nil ? "oort clean leaves it alone." : i.whereFrom + "."
        let kind = i.appName.map { "\(i.how), \($0)" } ?? i.how
        return DetailInfo(id: i.path, name: i.shownName, kind: kind, sentence: sentence, size: who(i), chip: chip, app: app)
    }
}


extension BackgroundItem {
    /// The name a person reads. A label or a plist's file name is tidied: `com.sample.nightly-backup` reads "Nightly
    /// backup". The raw label stays on the item's page as its quiet line.
    var shownName: String {
        let file = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        guard name == label || name == file, name.split(separator: ".").count >= 3 else { return name }
        return LeftoverName.name(name, keepGeneric: true)
    }
}

/// One item's page, on the Apps stage: who it is (the app's icon and name, or its tidied name), a strip of three marks
/// (how it runs, its program, who signed it), the states that keep it from oort clean's action as a mark and a few
/// words, and one quiet line with its raw paths, label and command. Back and its one action in the button row.
struct BackgroundItemStage: View {
    var model: AppsModel
    var item: BackgroundItem

    var body: some View {
        Stage(title: "Apps", figure: nil, sentence: nil) {
            BackgroundItemPage(model: model, item: item)
        } quiet: {
            QuietButton(title: "Back") { model.backgroundItemOpen = nil }
        } filled: {
            FilledButton(title: Self.title(model.offer(item)), enabled: !model.backgroundActing) { Task { await model.act(item) } }
        }
    }

    /// The one action's name: it says what the press does, and Turn on after Turn off shows it can be undone.
    static func title(_ o: BackgroundOffer) -> String {
        switch o {
        case .turnOff: "Turn off"
        case .turnOn: "Turn on"
        case .remove: "Remove"
        case .openLoginItems: "Open Login Items"
        }
    }
}

/// The middle of an item's page.
struct BackgroundItemPage: View {
    var model: AppsModel
    var item: BackgroundItem
    @Environment(\.appIcons) private var icons
    @Environment(\.stillHover) private var stillHover
    @State private var pointed: BackgroundMark.Part?

    static let iconSide: CGFloat = 56 // off-scale: the app's icon beside the page's title

    var body: some View {
        let marks = BackgroundMark.marks(item)
        let shown = pointed ?? stillHover.flatMap { h in marks.first { "background-mark-\($0.part)" == h }?.part }
        VStack(alignment: .leading, spacing: Space.l) {
            identity
                .onHover { pointed = $0 ? .label : nil }
            // The tiles take the height of the tallest one's words, the same in the three.
            HStack(alignment: .top, spacing: Space.xs) {
                ForEach(marks) { m in
                    BackgroundMarkTile(mark: m)
                        .onHover { inside in pointed = inside ? m.part : (pointed == m.part ? nil : pointed) }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .contextMenu { menu }
            states
            // The raw line sits with the rest of the page, under the tiles, at one height whatever it shows.
            rawLine(shown)
            Spacer(minLength: 0)
        }
    }

    /// The app's icon and name; without an app, the item's own block and its tidied name. The quiet line under it is
    /// the item's own name when the title is its app's, else its raw label.
    private var identity: some View {
        let app = model.backgroundApp(item)
        let title = item.appName ?? item.shownName
        let quiet: String = {
            if item.appName != nil, item.shownName != title { return item.shownName }
            if let l = item.label, l != title { return l }
            return Format.path(item.path, home: model.home)
        }()
        return MarkBlock(face: .title, spacing: Space.m) {
            if let app, let img = icons.icon(app) {
                Image(nsImage: img).resizable().interpolation(.high).frame(width: Self.iconSide, height: Self.iconSide)
            } else {
                RoundedRectangle(cornerRadius: AppTile.radius, style: .continuous)
                    .fill(BackgroundBlock.fill(BackgroundBlock.look(item)))
                    .overlay(Icon(item.leftover != nil ? .appMissing : .system, size: TypeStyle.titleSize - 6) // alone: centred on its plate
                        .foregroundStyle(BackgroundBlock.label(BackgroundBlock.look(item))))
                    .frame(width: Self.iconSide, height: Self.iconSide)
            }
        } words: {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(title).font(TypeStyle.title).foregroundStyle(Palette.text).lineLimit(1).truncationMode(.middle)
                Text(quiet).font(TypeStyle.body).foregroundStyle(Palette.secondaryText).lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .contextMenu { menu }
        .accessibilityElement(children: .combine)
    }

    /// What keeps it from oort clean's action, each as a mark and a few words, only when true: left alone and why,
    /// left by a removed app, a label another item uses, and what went wrong with the last action.
    @ViewBuilder private var states: some View {
        let lines = Self.states(item, offer: model.offer(item))
        if !lines.isEmpty || model.backgroundMessage != nil {
            VStack(alignment: .leading, spacing: Space.xs) {
                ForEach(lines, id: \.words) { l in
                    MarkText(face: .medium) {
                        MarkGlyph(icon: l.mark, face: .medium, tone: l.tone).accessibilityHidden(true)
                    } words: {
                        (Text(l.words).font(TypeStyle.medium).foregroundStyle(Palette.text)
                            + Text(l.why.map { " \($0)" } ?? "").font(TypeStyle.body).foregroundStyle(Palette.secondaryText))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
                if let m = model.backgroundMessage {
                    MarkText(face: .body) {
                        MarkGlyph(icon: .attention, face: .body, tone: Palette.problem).accessibilityHidden(true)
                    } words: {
                        Text(m).font(TypeStyle.body).foregroundStyle(Palette.problem).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    struct StateLine { var mark: OortIcon; var tone: Tone; var words: String; var why: String? }

    static let canGoTone = Tone(Category.fill(.canGo, step: 0, dark: false), Category.fill(.canGo, step: 0, dark: true))

    /// The page's state lines. Each answers what the old sentences said, in as few words as hold the caution.
    static func states(_ i: BackgroundItem, offer: BackgroundOffer) -> [StateLine] {
        var out: [StateLine] = []
        if let why = i.leaveAlone { out.append(StateLine(mark: .encrypted, tone: Palette.graphite, words: "oort clean leaves it alone.", why: why)) }
        if i.leftover != nil {
            let names = i.associated.isEmpty ? "No installed app names it." : "It names \(i.associated.joined(separator: ", ")), not installed here."
            out.append(StateLine(mark: .appMissing, tone: canGoTone, words: "Left by a removed app.", why: names))
        }
        if i.sameLabel {
            let why: String? = offer == .remove ? "Remove takes only its plist." : i.leaveAlone == nil && i.kind == .yourAgent ? "Turning it off could turn off the other." : nil
            out.append(StateLine(mark: .attention, tone: Palette.secondaryText, words: BackgroundItem.sameLabelNote, why: why))
        }
        return out
    }

    /// The raw strings: the pointed mark's, else the plist's place. Selectable, and the context menu copies them.
    private func rawLine(_ part: BackgroundMark.Part?) -> some View {
        Text(Self.raw(item, part: part, home: model.home))
            .font(TypeStyle.body).monospacedDigit().foregroundStyle(Palette.secondaryText)
            .lineLimit(1).truncationMode(.middle)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, minHeight: Size.control, maxHeight: Size.control, alignment: .leading)
            .contentShape(Rectangle())
            .contextMenu { menu }
    }

    static func raw(_ i: BackgroundItem, part: BackgroundMark.Part?, home: String) -> String {
        switch part {
        case .program:
            // The raw command: the program's whole path with what it is given. The tile says it short (`sh -c ...`).
            let path = i.program.map { Format.path($0, home: home) }
            if let r = i.runs, let p = path {
                let given = r.split(separator: " ", maxSplits: 1).dropFirst().first.map { " " + $0 } ?? ""
                return p + given
            }
            return path ?? Format.path(i.path, home: home)
        case .signed:
            if let t = i.signer?.teamId { return "Team \(t)" }
            return i.runs ?? i.program.map { Format.path($0, home: home) } ?? Format.path(i.path, home: home)
        case .label:
            return i.label ?? Format.path(i.path, home: home)
        case .runs, .none:
            return Format.path(i.path, home: home)
        }
    }

    @ViewBuilder private var menu: some View {
        Button("Show in Finder") { model.services.reveal(item.path) }
        Button("Copy Path") { copy(item.path) }
        if let p = item.program { Button("Copy Program Path") { copy(p) } }
        if let l = item.label { Button("Copy Label") { copy(l) } }
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}

/// One of the three marks on an item's page: how it runs, its program, who signed it.
struct BackgroundMark: Identifiable, Equatable {
    enum Part: String { case runs, program, signed, label }
    var part: Part
    var mark: OortIcon
    /// The mark's own colour, when its state has one (a program that is gone).
    var tone: Tone? = nil
    var title: String
    var value: String
    var second: String?
    var id: String { part.rawValue }

    static func marks(_ i: BackgroundItem) -> [BackgroundMark] { [runs(i), program(i), signed(i)] }

    static func runs(_ i: BackgroundItem) -> BackgroundMark {
        let off = i.turnedOff == true || i.disabledInPlist
        let mark: OortIcon = off ? .sleep : i.insideApp ? .apps : i.startsByItself ? .clock : .reload
        let place: String = switch i.kind {
        case .yourAgent: "Yours"
        case .everyUserAgent: "For every user"
        case .daemon: "For the whole Mac"
        case .appLoginItem, .appAgent, .appDaemon: "Inside the app"
        }
        return BackgroundMark(part: .runs, mark: mark, title: "Runs", value: i.how, second: place)
    }

    static func program(_ i: BackgroundItem) -> BackgroundMark {
        // A macOS tool is described by what it runs (`sh -c ...`), else the program's file name.
        let name = i.runsMacOSTool ? i.runs ?? i.program.map { ($0 as NSString).lastPathComponent } : i.program.map { ($0 as NSString).lastPathComponent }
        switch i.programState {
        case .present: return BackgroundMark(part: .program, mark: .file, title: "Program", value: "On this Mac", second: name)
        case .missing: return BackgroundMark(part: .program, mark: .appMissing, tone: BackgroundItemPage.canGoTone, title: "Program", value: "Gone", second: name)
        case .notChecked: return BackgroundMark(part: .program, mark: .unknown, title: "Program", value: "Not looked at", second: name)
        case .notRead: return BackgroundMark(part: .program, mark: .unknown, title: "Program", value: "Not read", second: "In a place oort clean does not read")
        case .none: return BackgroundMark(part: .program, mark: .minus, title: "Program", value: "None named", second: nil)
        }
    }

    static func signed(_ i: BackgroundItem) -> BackgroundMark {
        if let s = i.signer { return BackgroundMark(part: .signed, mark: .privacy, title: "Signed", value: s.name ?? "A developer", second: s.teamId.map { "Team \($0)" }) }
        if i.runsMacOSTool { return BackgroundMark(part: .signed, mark: .terminal, title: "Signed", value: "A macOS tool", second: "Runs what its plist gives it") }
        switch i.programState {
        case .present: return BackgroundMark(part: .signed, mark: .attention, title: "Signed", value: "Not signed", second: nil)
        case .missing: return BackgroundMark(part: .signed, mark: .unknown, title: "Signed", value: "Not known", second: "Its program is gone")
        case .notRead: return BackgroundMark(part: .signed, mark: .unknown, title: "Signed", value: "Not known", second: "Its program was not read")
        case .notChecked, .none: return BackgroundMark(part: .signed, mark: .unknown, title: "Signed", value: "Not known", second: nil)
        }
    }
}

/// A mark's tile: the mark and what it answers, its state in a few words, and one quiet line. Even width; as tall as
/// its words, and the row gives the three the height of the tallest.
struct BackgroundMarkTile: View {
    var mark: BackgroundMark

    static let markSize: CGFloat = 24 // off-scale: the mark as the tile's picture (drawn 1.4 times this)

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            // The mark is the tile's picture, at its top; the words follow it. The mark has one height in every tile,
            // so the three titles share a line.
            Icon(mark.mark, size: Self.markSize).foregroundStyle(mark.tone ?? Palette.text) // alone: the tile's picture, above its words
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(mark.title).font(TypeStyle.body).foregroundStyle(Palette.secondaryText).lineLimit(1)
                Text(mark.value).font(TypeStyle.heading).foregroundStyle(Palette.text).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let second = mark.second {
                    Text(second).font(TypeStyle.body).foregroundStyle(Palette.secondaryText).lineLimit(2).truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(Space.s)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.box, in: RoundedRectangle(cornerRadius: Radius.box, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(mark.title): \(mark.value)")
        .accessibilityValue(mark.second ?? "")
    }
}
