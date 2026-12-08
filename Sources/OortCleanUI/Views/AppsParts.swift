// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The pieces the Apps pages share (docs/DESIGN.md section 7, "Apps"): a removed app's name and plate, the mark and the
// short evidence of each part, the bar that splits a whole into its parts, and a removed app's row that opens in place.

import OortCleanCore
import SwiftUI

// MARK: a removed app's name

/// A person's name for a removed app. Nothing of a removed app names it in words that can be read without a new
/// permission (its windows' titles can be a document's name), so the name is a tidy form of its identifier's last
/// parts: `com.northwind.PhotoRestorationStudio` reads "Photo Restoration Studio". The identifier itself stays on
/// the row's second line.
public enum LeftoverName {
    /// Words that name what kind of program it was rather than which; dropped while something else is left.
    static let generic: Set<String> = ["client", "app", "application", "mac", "macos", "osx", "desktop", "helper", "agent",
                                       "launcher", "extension", "service", "daemon", "plugin", "ui"]

    /// The names of a list of removed apps. Two that would read the same keep their generic words.
    public static func names(_ list: [Leftover]) -> [String: String] {
        var out: [String: String] = [:]
        for l in list { out[l.id] = name(l.bundleId) }
        let seen = Dictionary(grouping: list, by: { out[$0.id] ?? "" })
        for (_, same) in seen where same.count > 1 { for l in same { out[l.id] = name(l.bundleId, keepGeneric: true) } }
        return out
    }

    public static func name(_ id: String, keepGeneric: Bool = false) -> String {
        let parts = id.split(separator: ".").map(String.init)
        guard parts.count >= 3 else { return id }
        var rest = Array(parts.dropFirst(2)).filter { !looksGenerated($0) }
        let specific = rest.filter { !generic.contains($0.lowercased()) }
        if !keepGeneric, !specific.isEmpty { rest = specific }
        if rest.isEmpty || (!keepGeneric && specific.isEmpty) { rest = [parts[1]] }
        let joined = rest.map(words).joined(separator: " ")
        guard let first = joined.first else { return id }
        return first.uppercased() + joined.dropFirst()
    }

    /// A random tag a browser or a store gives (`kjbdgfilnfhdoflbpgamdcdgpehopbep`, a UUID): no name to read.
    static func looksGenerated(_ s: String) -> Bool {
        if s.count >= 16, s.allSatisfy({ ("a"..."p").contains($0) }) { return true }
        if s.count >= 12, s.allSatisfy({ $0.isHexDigit || $0 == "-" }), s.contains(where: \.isNumber) { return true }
        return false
    }

    /// `PhotoRestorationStudio` -> "Photo Restoration Studio", `notes-desktop` -> "notes desktop", `VSCode` -> "VS Code".
    /// The name as a whole starts with a capital; the rest keeps the identifier's own case.
    static func words(_ s: String) -> String {
        var out = ""
        let chars = Array(s)
        for (i, c) in chars.enumerated() {
            if c == "-" || c == "_" { out.append(" "); continue }
            if i > 0, c.isUppercase {
                let prev = chars[i - 1], next = i + 1 < chars.count ? chars[i + 1] : nil
                if prev.isLowercase || prev.isNumber || (prev.isUppercase && next?.isLowercase == true) { out.append(" ") }
            }
            out.append(c)
        }
        return out
    }
}

// MARK: a part's look

/// The mark and the short evidence of an app's part.
enum PartLook {
    /// The set's mark for the kind of thing a part is.
    static func mark(_ p: AppPart) -> OortIcon {
        switch p.placeId {
        case "app-bundle": .apps
        case "app-container": .box
        case "app-group-container": .cube
        case "app-support", "app-support-by-name": .folder
        case "app-caches": .caches
        case "app-preferences", "app-preferences-byhost": .settings
        case "app-saved-state": .desktop
        case "app-http-storage", "app-webkit", "app-cookies": .globe
        case "app-logs": .documents
        case "app-scripts": .terminal
        case "app-launch-agent", "app-leftover-agent": .clock
        default: p.evidence == .appBundle ? .apps : .file
        }
    }

    /// How the part was tied to its app, in a few words, when the path does not show it already. A part named exactly
    /// with the identifier says nothing more: its path ends with that name, drawn in the text colour.
    static func phrase(_ p: AppPart) -> String? {
        switch p.evidence {
        case .appBundle, .identifierName, .nameHint: nil
        case .identifierByHost: "Named with the identifier and this Mac's id"
        case .containerMetadata: "Its own record names the app"
        case .groupEntitlement: "The app's signature names it"
        case .launchAgentNamesApp: "Its plist names the app"
        case .launchAgentProgramGone: "Its program is gone"
        }
    }
}

// MARK: plates

/// A removed app's plate: the set's `app-missing` mark on the apps tile's tint, where an app's own icon would be.
/// The app is gone, and Launch Services knows no copy of it outside a Trash (docs/RULES.md), so no icon is left to show.
struct MissingAppPlate: View {
    static let side: CGFloat = 32 // off-scale: the plate beside a two-line row
    var body: some View {
        RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
            .fill(AppTile.fill)
            .overlay(Icon(.appMissing, size: TypeStyle.headingSize).foregroundStyle(AppTile.label)) // alone: centred on its plate
            .frame(width: Self.side, height: Self.side)
            .accessibilityHidden(true)
    }
}

// MARK: the bar of parts

/// A whole split into its parts, largest first: one pill, each part a block with a 2 pt gap, the ticked share of
/// each filled in. Parts too thin to draw on their own join into one block at the end, so the bar never lies about a
/// size it cannot show. The chosen share grows in place as ticks change.
struct ShareBar: View {
    struct Part: Identifiable, Equatable {
        var id: String
        var bytes: Int64
        var chosen: Int64
    }

    var parts: [Part]
    var height: CGFloat = Size.bar
    /// The part's colour when it is not ticked, and the colour of what is ticked.
    var rest: Tone = MapTones.swatch(.held)
    var chosen: Tone = MapTones.swatch(.canGo)
    static let gap: CGFloat = 2 // off-scale: the seam between two parts, the track showing through
    static let least: CGFloat = 3 // off-scale: below this a part joins the last block

    /// The blocks drawn for a width: their widths and chosen shares, the thin ones joined at the end. Largest first,
    /// or with `inOrder` in the parts' own order (the list's under the bar), the thin ones still joined at the end.
    static func blocks(_ parts: [Part], width: CGFloat, inOrder: Bool = false) -> [(id: String, width: CGFloat, chosen: Double)] {
        let shown = parts.filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }
        let total = shown.reduce(Int64(0)) { $0 + $1.bytes }
        guard total > 0, width > 0 else { return [] }
        var keep = shown.count
        // Fewer blocks leave more room, so settle on the largest count whose smallest block still draws.
        while keep > 1 {
            let room = width - gap * CGFloat(keep - 1)
            let tail = shown[(keep - 1)...].reduce(Int64(0)) { $0 + $1.bytes }
            let thinnest = min(shown[keep - 2].bytes, tail)
            if room * CGFloat(Double(thinnest) / Double(total)) >= least { break }
            keep -= 1
        }
        let room = width - gap * CGFloat(keep - 1)
        // The blocks that draw on their own, in the order asked for; the thin rest as one block at the end.
        let alone = keep == shown.count ? shown : Array(shown[..<(keep - 1)])
        let rest = keep == shown.count ? [] : Array(shown[(keep - 1)...])
        let ids = Set(alone.map(\.id))
        let ordered = inOrder ? parts.filter { ids.contains($0.id) } : alone
        let groups = ordered.map { [$0] } + (rest.isEmpty ? [] : [rest])
        var out: [(String, CGFloat, Double)] = []
        for group in groups {
            let b = group.reduce(Int64(0)) { $0 + $1.bytes }, c = group.reduce(Int64(0)) { $0 + min($1.chosen, $1.bytes) }
            out.append((group.count == 1 ? group[0].id : "rest", room * CGFloat(Double(b) / Double(total)), Double(c) / Double(b)))
        }
        return out
    }

    var body: some View {
        GeometryReader { g in
            let inner = max(0, g.size.width - 2 * Radius.barInset)
            HStack(spacing: Self.gap) {
                ForEach(Self.blocks(parts, width: inner), id: \.id) { b in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(rest)
                        Rectangle().fill(chosen).frame(width: b.width * b.chosen)
                    }
                    .frame(width: b.width)
                }
                Spacer(minLength: 0)
            }
            .frame(width: inner, height: max(0, height - 2 * Radius.barInset))
            .clipShape(Capsule()) // a pill: the corner rule's exception
            .padding(Radius.barInset)
            .animation(Motion.curve(Motion.glide), value: parts)
        }
        .frame(height: height)
        .background(Capsule().fill(Palette.track)) // a pill
        .accessibilityHidden(true)
    }
}

// MARK: blocks as a bar

/// A whole as one calm bar of blocks, in the order of the list under it, each as wide as its share, what is chosen filling in with the
/// colour of what can go, the rest in the apps tint, with the same seams as the bar of a list (`ShareBar.blocks`:
/// blocks too thin to draw join at the end). One fixed height at every window size (2026-12-07; before, the blocks
/// took the room the list left and filled most of a tall window), so the list under it, the control, keeps the room.
/// A block says its mark, name and size on one line where they fit whole, else its mark and size, else its size, else
/// its mark, else nothing: the size shows wherever it fits, and a block too small for a mark is plain. An app's page draws its parts with it, the leftovers page each removed app. Nothing to press: the rows
/// below are the controls.
struct BlockRow: View {
    struct Item: Identifiable, Equatable {
        var id: String
        var bytes: Int64
        var chosen: Int64
        var mark: OortIcon
        var name: String
    }
    var items: [Item]

    /// The bar's one height: a row's, so one line of words sits in it.
    static let height: CGFloat = Size.row
    /// Under this height (the thin bar of nearly nothing) a block has no words.
    static let wordsLeast: CGFloat = Size.textRow

    var body: some View {
        GeometryReader { g in
            let shares = items.map { ShareBar.Part(id: $0.id, bytes: $0.bytes, chosen: $0.chosen) }
            let blocks = ShareBar.blocks(shares, width: g.size.width, inOrder: true)
            let h = g.size.height
            let radius = min(Radius.small, h / 2)
            HStack(spacing: ShareBar.gap) {
                ForEach(blocks, id: \.id) { b in
                    let item = items.first { $0.id == b.id }
                    ZStack(alignment: .leading) {
                        Rectangle().fill(AppTile.fill)
                        Rectangle().fill(MapTones.swatch(.canGo)).frame(width: b.width * b.chosen).frame(maxWidth: .infinity, alignment: .leading)
                        if let item, h >= Self.wordsLeast {
                            // The words only where they fit whole, on one line.
                            ViewThatFits(in: .horizontal) {
                                MarkText(item.mark, face: .medium) {
                                    Text(item.name)
                                    Text(Format.bytes(item.bytes)).font(TypeStyle.amount)
                                }
                                .fixedSize()
                                amount(item).fixedSize()
                                Text(Format.bytes(item.bytes)).font(TypeStyle.amount).lineLimit(1).fixedSize()
                                Icon(item.mark, size: TypeStyle.bodySize).fixedSize() // alone: the block's only mark, centred in it
                                Color.clear.frame(width: 0, height: 0)
                            }
                            .foregroundStyle(b.chosen >= 0.5 ? Self.labelOnCanGo : AppTile.label)
                            .padding(.horizontal, Space.s)
                            // The words' capitals centred in the block, not their line box.
                            .capsCentred(.medium, height: h, horizontal: .leading)
                            .frame(width: b.width, alignment: .leading)
                        }
                    }
                    .frame(width: b.width, height: h)
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                }
                Spacer(minLength: 0)
            }
            .animation(Motion.curve(Motion.glide), value: shares)
        }
        .accessibilityHidden(true)
    }

    private func amount(_ item: Item) -> some View {
        MarkText(item.mark, Format.bytes(item.bytes), face: .amount)
    }

    /// Words on a block of what can go: the label colour the category gives that fill.
    static let labelOnCanGo = Tone(Category.label(on: Category.fill(.canGo, step: 0, dark: false)),
                                   Category.label(on: Category.fill(.canGo, step: 0, dark: true)))
}

// MARK: a removed app's row

/// One removed app: its tick for every part at once, its plate, its name with the identifier under it, its share of
/// all leftovers as a bar, its size, and a chevron. The rest of the row opens its parts in place, under it; nothing
/// above it moves.
struct LeftoverRow: View {
    var model: AppsModel
    var leftover: Leftover
    var name: String
    /// All leftovers together: the bar's full length.
    var total: Int64
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let l = leftover
        let open = model.leftoverIsOpen(l)
        let chosen = model.leftoverTickedBytes(l)
        VStack(alignment: .leading, spacing: 0) {
            // The tick, the size and the chevron on the name's line; the plate stands for the name and its identifier.
            TextLine(face: .medium, spacing: Space.xs) {
                CheckBox(state: tickState, enabled: l.parts.contains(where: \.removable), label: name,
                         refusal: "Nothing here can be ticked") { model.toggleLeftoverApp(l) }
                    // The box lines up with the parts' ticks; its target is still a full control.
                    .padding(.horizontal, -(Size.control - Size.icon) / 2)
                    .markBeside(.medium)
                PlateButton(help: "\(name), \(l.bundleId). \(l.why)") {
                    withAnimation(reduceMotion ? nil : Motion.curve(Motion.fade)) { model.toggleLeftoverExpanded(l) }
                } label: {
                    MarkBlock(face: .medium, spacing: Space.s) {
                        MissingAppPlate()
                    } words: {
                      TextLine(face: .medium, spacing: Space.s) {
                        // The name takes what the bar leaves; every row's bar starts at the same place.
                        NameAndBar(bar: model.leftovers.count > 1 ? ShareLine.length : { _ in 0 }) {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(name).font(TypeStyle.medium).foregroundStyle(Palette.text).lineLimit(1)
                                Text(l.bundleId).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                                    .lineLimit(1).truncationMode(.middle)
                            }
                            // Its share of everything removed apps left; with one removed app it would always be whole.
                            ShareLine(found: l.allocated, chosen: chosen, total: total)
                        }
                        Text(Format.bytes(l.allocated)).font(TypeStyle.amount).foregroundStyle(Palette.text)
                            .frame(minWidth: GroupBar.amountWidth, alignment: .trailing)
                        MarkGlyph(icon: .chevron, face: TextFace.medium.chevron, tone: Palette.secondaryText)
                            .rotationEffect(.degrees(open ? 90 : 0))
                            .markBeside(.medium, column: Size.check)
                      }
                    }
                    .padding(.vertical, Space.xxs)
                    .frame(minHeight: Size.row + Space.xs)
                }
                .accessibilityLabel("\(name), \(l.bundleId), \(Format.bytes(l.allocated)). \(l.why)")
                .accessibilityValue(open ? "open" : "closed")
            }
            if open {
                VStack(alignment: .leading, spacing: 0) {
                    // Why oort clean calls the app removed, once, where its parts are.
                    Text(Self.why(l.why)).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: Size.textRow, alignment: .leading)
                    ForEach(l.parts) { p in
                        PartRow(part: p, ticked: model.leftoverTicked.contains(p.id), frees: model.upTo(p), home: model.home,
                                freesNote: model.freesNote(p), reveal: { model.services.reveal($0) },
                                trailingGap: Size.check + Space.s) { model.toggleLeftover(p) }
                    }
                }
                .padding(.leading, Self.indent)
                .padding(.bottom, Space.xs)
                .transition(.opacity)
            }
        }
    }

    /// The parts start under the name: past the tick and the plate.
    static let indent = Size.icon + Space.xs + MissingAppPlate.side + Space.s

    private var tickState: CheckBox.State {
        switch model.leftoverTick(leftover) {
        case .none: .off
        case .some: .mixed
        case .all: .on
        }
    }

    /// The reason without its first clause, which the page already says ("left by removed apps"): "No app with this
    /// identifier is on this Mac, and it once saved its windows." reads "It once saved its windows." VoiceOver and
    /// the row's tooltip keep the whole sentence.
    static func why(_ s: String) -> String {
        let lead = "No app with this identifier is on this Mac, and "
        guard s.hasPrefix(lead) else { return s }
        let rest = s.dropFirst(lead.count)
        if rest.hasPrefix("macOS") { return "Not on this Mac. " + rest }
        return "Not on this Mac. " + rest.prefix(1).uppercased() + rest.dropFirst()
    }
}

/// A removed app's share of all leftovers: a thin pill as long as the room the row gives it, filled to the share,
/// the ticked part in the colour of what goes. Its length follows the row, so a wide window has no empty middle.
struct ShareLine: View {
    var found: Int64
    var chosen: Int64
    var total: Int64
    /// The bar's length as a share of the room for the name and the bar together, between its least and most.
    static func length(_ room: CGFloat) -> CGFloat { min(320, max(48, (room * 0.42).rounded())) } // off-scale

    var body: some View {
        GeometryReader { g in
            let f = total > 0 ? g.size.width * CGFloat(Double(found) / Double(total)) : 0
            let c = found > 0 ? f * CGFloat(Double(min(chosen, found)) / Double(found)) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.track) // pills: the corner rule's exception
                Capsule().fill(MapTones.swatch(.held)).frame(width: max(f, f > 0 ? Size.thinBar : 0))
                Capsule().fill(MapTones.swatch(.canGo)).frame(width: max(c, c > 0 ? Size.thinBar : 0))
            }
            .frame(height: Size.thinBar)
            .frame(maxHeight: .infinity)
            .animation(Motion.curve(Motion.glide), value: chosen)
        }
        .frame(height: Size.thinBar)
        .accessibilityHidden(true)
    }
}

/// A row's name at the left and its bar at the right: the bar takes `bar(room)` (none when it is 0), the name the
/// rest, with a 16 pt gap. Every row of a list has the same room, so their bars line up.
struct NameAndBar: Layout {
    var bar: (CGFloat) -> CGFloat

    init(bar: @escaping (CGFloat) -> CGFloat) { self.bar = bar }
    init(bar: CGFloat) { self.bar = { _ in bar } }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 400
        let b = bar(w)
        let nameW = max(0, w - (b > 0 ? b + Space.m : 0))
        let h = subviews.first.map { $0.sizeThatFits(ProposedViewSize(width: nameW, height: nil)).height } ?? 0
        return CGSize(width: w, height: h)
    }

    func placeSubviews(in r: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let b = bar(r.width)
        let nameW = max(0, r.width - (b > 0 ? b + Space.m : 0))
        subviews.first?.place(at: CGPoint(x: r.minX, y: r.midY), anchor: .leading, proposal: ProposedViewSize(width: nameW, height: r.height))
        guard subviews.count > 1 else { return }
        subviews[1].place(at: CGPoint(x: r.maxX - b, y: r.midY), anchor: .leading, proposal: ProposedViewSize(width: b, height: Size.thinBar))
    }

    /// The name's baselines are the row's, so the row's mark and size sit on its text (MarkText.swift).
    func explicitAlignment(of guide: VerticalAlignment, in r: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? {
        guard guide == .firstTextBaseline || guide == .lastTextBaseline, let name = subviews.first else { return nil }
        let b = bar(r.width)
        let d = name.dimensions(in: ProposedViewSize(width: max(0, r.width - (b > 0 ? b + Space.m : 0)), height: r.height))
        return r.minY + (r.height - d.height) / 2 + d[guide]
    }
}
