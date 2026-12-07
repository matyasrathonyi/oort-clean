// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The Apps tab: an icon grid where each app's tile is sized by its true size (the app and what belongs to it). It
// opens simple (docs/DESIGN.md section 7): the grid, one headline, one sentence, one filled button when leftovers
// of removed apps were found, and a quiet "Details". Pressing an app opens its page in the same pane; removing it
// shows the exact list, folds its tile away and ends in the result, all states of the pane (section 5).

import AppKit
import OortCleanCore
import SwiftUI

/// Where an app's icon comes from. The app asks the Finder's icon service; the offscreen renders use sample icons.
public struct AppIconSource: Sendable {
    public var icon: @MainActor @Sendable (AppBundle) -> NSImage?

    public init(icon: @escaping @MainActor @Sendable (AppBundle) -> NSImage?) { self.icon = icon }

    @MainActor static var cache: [String: NSImage] = [:]

    public static let workspace = AppIconSource { b in
        if let i = cache[b.path] { return i }
        let i = NSWorkspace.shared.icon(forFile: b.path)
        cache[b.path] = i
        return i
    }
}

extension EnvironmentValues {
    @Entry public var appIcons: AppIconSource = .workspace
}

struct AppsView: View {
    var model: AppsModel
    /// The volume's size, for the meter once space was freed.
    var capacity: Int64? = nil
    /// The Map's categories, for the disk's used part.
    var bands: [DiskBand] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.live) private var live
    @Environment(\.stillProgress) private var still
    @State private var progress = 1.0
    @State private var showList = false

    private var paneState: CleanPaneState { CleanPaneState(model.step) }
    private var capacityForMeter: Int64? { capacity }

    var body: some View {
        Group {
            if !paneState.isActive, let a = model.openApp {
                Page(title: "Apps") { EmptyView() } content: { AppPage(model: model, app: a) } footer: { AppPageButtons(model: model, app: a) }
            } else if !paneState.isActive && model.leftoversOpen {
                let back = { withAnimation(Motion.reveal(reduceMotion: reduceMotion)) { model.leftoversOpen = false } }
                Page(title: "Apps") { EmptyView() } content: { LeftoversPane(model: model) } footer: { LeftoversButtons(model: model, back: back) }
            } else if !paneState.isActive && model.backgroundOpen {
                if let i = model.openBackgroundItem {
                    Page(title: "Apps") { EmptyView() } content: { BackgroundItemPage(model: model, item: i) } footer: { BackgroundItemButtons(model: model, item: i) }
                } else {
                    BackgroundStage(model: model)
                }
            } else {
                stage
            }
        }
        .task { await model.appear() }
        .cleanRoll(model.step, progress: $progress)
        .onChange(of: model.step) { showList = false }
        .animation(Motion.reveal(reduceMotion: reduceMotion), value: model.open)
        .animation(Motion.reveal(reduceMotion: reduceMotion), value: model.backgroundItemOpen)
        .animation(Motion.reveal(reduceMotion: reduceMotion), value: paneState.isActive)
        .onChange(of: model.step) { _, s in if s == .none && model.leftovers.isEmpty { model.leftoversOpen = false } }
    }

    /// The grid on the stage, and a removal's steps around the app's tile.
    private var stage: some View {
        let active = paneState.isActive
        let parts = CleanParts(flow: model, step: model.step, progress: still ?? progress)
        return Stage(title: active ? parts.title : "Apps", figure: active ? parts.figure : figure,
                     sentence: active ? parts.sentence : sentence, note: active ? parts.note : nil,
                     noteTone: parts.problem ? Palette.problem : Palette.secondaryText, settle: parts.settle) {
            if active {
                VStack(alignment: .leading, spacing: Space.m) {
                    foldingTile
                    if parts.plan != nil {
                        CleanReviewList(parts: parts)
                    } else {
                        if let m = parts.meter(capacity: capacity) {
                            // Under the tile the meter is the picture: it takes the rest of the room unless a list
                            // shares it.
                            DiskPicture(capacity: m.capacity, before: m.before, given: max(0, m.after - m.before), bands: bands, progress: parts.rolled, after: m.after,
                            fromHeld: !parts.flow.freesAtOnce)
                                .stageBand(parts.listBelow(showList: showList, capacity: capacity) ? DiskPicture.compactHeight : nil,
                                           least: DiskPicture.leastHeight)
                        }
                        // Without a meter (the space is not freed yet, or the volume's figures are missing) the tile has
                        // folded away, so the list of what went is the picture; the stage is never left empty.
                        if (showList || parts.meter(capacity: capacityForMeter) == nil) && !parts.rows.isEmpty { CleanList(rows: parts.rows) }
                    }
                }
            } else {
                // The grid fills the room the stage gives it, like the Map and the pile: the tiles grow together with
                // the window, each still sized by its true size. When they cannot all fit at their least size, the
                // grid scrolls.
                VStack(alignment: .leading, spacing: Space.m) {
                    GeometryReader { g in
                        scroll {
                            VStack(alignment: .leading, spacing: Space.l) {
                                if model.detail { controls }
                                grid(room: CGSize(width: g.size.width, height: g.size.height - (model.detail ? Size.control + Space.l : 0)))
                                if model.detail { details }
                            }
                        }
                    }
                    // The detail line under the grid, there while the grid is: the app pointed at, or the hint.
                    if !model.shown.isEmpty { AppsDetailLine(model: model) }
                }
            }
        } quiet: {
            if active {
                CleanQuiet(parts: parts, showList: $showList)
            } else if model.phase == .ready {
                QuietButton(title: model.detail ? "Hide details" : "Details") {
                    withAnimation(Motion.reveal(reduceMotion: reduceMotion)) { model.detail.toggle() }
                }
                QuietButton(title: "Runs in the background") {
                    withAnimation(Motion.reveal(reduceMotion: reduceMotion)) { Task { await model.openBackground() } }
                }
                // Under 1 MB what removed apps left is nearly nothing: it is offered quietly, not as the page's action.
                if !model.leftovers.isEmpty && model.leftoverBytes < LeftoversPane.small {
                    QuietButton(title: "Review leftovers \(Format.bytes(model.leftoverBytes))") {
                        withAnimation(Motion.reveal(reduceMotion: reduceMotion)) { model.leftoversOpen = true }
                    }
                }
            }
        } filled: {
            if active {
                CleanFilled(parts: parts)
            } else if !model.leftovers.isEmpty && model.leftoverBytes >= LeftoversPane.small {
                FilledButton(title: "Review leftovers \(Format.bytes(model.leftoverBytes))") {
                    withAnimation(Motion.reveal(reduceMotion: reduceMotion)) { model.leftoversOpen = true }
                }
            }
        }
    }

    private func scroll<C: View>(@ViewBuilder _ c: () -> C) -> some View { StageScroll(content: c()) }

    // MARK: the grid

    @ViewBuilder private func grid(room: CGSize) -> some View {
        switch model.phase {
        case .idle:
            StageCalm(symbol: .apps, line: "Reading the apps in Applications.").frame(height: 320)
        case .scanning where model.report == nil:
            StageCalm(symbol: .apps, line: "Reading the apps in Applications.").frame(height: 320)
        case .failed(let why):
            StageCalm(symbol: .reload, line: "The apps could not be read. \(why)").frame(height: 320)
        default:
            let largest = model.apps.first?.trueSize ?? 1
            let k = AppsGridLayout.fill(model.shown.map { AppTile.side($0.trueSize, largest: largest) }, in: room, spacing: Space.xs)
            AppsGridLayout(spacing: Space.xs) {
                ForEach(Array(model.shown.enumerated()), id: \.element.id) { i, a in
                    AppTile(app: a, side: (AppTile.side(a.trueSize, largest: largest) * k).rounded(), lastUsed: model.lastUsed[a.bundle.path],
                            action: { Task { await model.openPage(a) } },
                            hovering: { inside in HoverTarget.update(&model.hovered, id: a.bundle.path, inside: inside) })
                    .transition(reduceMotion ? .opacity
                                : .scale(scale: 0.2).combined(with: .opacity)
                                    .animation(Motion.curve(Motion.glide).delay(SceneMotion.delay(rank: i))))
                }
            }
            .animation(Motion.curve(Motion.glide), value: model.shown.map(\.id))
        }
    }

    private var figure: StageFigure? {
        if model.report == nil { return StageFigure(text: " ", value: 0) }
        return StageFigure(text: Format.bytes(model.total), value: Double(model.total), qualifier: "in \(Format.count(model.apps.count, "app", "apps"))")
    }

    private var sentence: String {
        if model.phase == .scanning && model.report == nil { return "Reading the apps." }
        return model.leftovers.isEmpty ? "Each app is sized with what belongs to it. Press one to see its parts."
            : "Each app is sized with what belongs to it. Removed apps left \(Format.bytes(model.leftoverBytes))."
    }

    // MARK: details

    private var controls: some View {
        HStack(spacing: Space.xs) {
            SearchField(text: Binding(get: { model.search }, set: { model.search = $0 }),
                        wantsFocus: Binding(get: { model.wantsSearchFocus }, set: { model.wantsSearchFocus = $0 }))
            ForEach(AppsModel.Sort.allCases, id: \.self) { s in
                Chip(title: sortTitle(s), symbol: model.sort == s ? .check : nil) { model.sort = s }
                    .accessibilityAddTraits(model.sort == s ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
    }

    private func sortTitle(_ s: AppsModel.Sort) -> String {
        switch s {
        case .size: "Largest"
        case .name: "Name"
        case .lastUsed: "Least used"
        }
    }

    @ViewBuilder private var details: some View {
        if model.sort == .lastUsed {
            Text("Last used is the date Spotlight records when an app is opened. It is missing when Spotlight is off for the disk or never saw the app open.")
                .font(TypeStyle.body).foregroundStyle(Palette.secondaryText).fixedSize(horizontal: false, vertical: true)
        }
        if let unseen = model.report?.unseen, !unseen.isEmpty {
            VStack(alignment: .leading, spacing: Space.xs) {
                SectionHeading(title: "Not looked at")
                Text("Without Full Disk Access, macOS keeps apps' containers and shared containers closed to other apps, so their size is not counted and leftovers there are not found.")
                    .font(TypeStyle.body).foregroundStyle(Palette.secondaryText).fixedSize(horizontal: false, vertical: true)
                QuietButton(title: "Open Full Disk Access settings") { model.services.openSettings(Services.fullDiskAccessURL) }
            }
        }
        if !model.held.isEmpty { heldBox }
        HStack {
            Spacer()
            QuietButton(title: "Look again") { Task { await model.scan() } }
        }
    }

    private var heldBox: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionHeading(title: "Recently removed from Apps")
            Box {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text("Kept 7 days from their removal, then deleted for good. Put one back to its exact place, or free the space now.")
                        .font(TypeStyle.body).foregroundStyle(Palette.secondaryText).fixedSize(horizontal: false, vertical: true)
                    if let m = model.message { Text(m).font(TypeStyle.body).foregroundStyle(Palette.problem) }
                    ForEach(model.held) { h in
                        ForEach(h.entries) { e in
                            ItemRow(title: Format.name(e.originalPath), detail: "Kept until \(Format.day(h.keepUntil))") {
                                Swatch(kind: .held)
                            } trailing: {
                                Text(Format.bytes(e.allocated)).font(TypeStyle.amount)
                                QuietButton(title: "Put back") { Task { await model.putBack(h, only: e) } }
                            }
                        }
                        HStack {
                            Spacer()
                            QuietButton(title: "Free \(Format.bytes(h.bytes)) now") { Task { await model.freeNow(h.folder) } }
                        }
                    }
                }
            }
        }
    }

    // MARK: the removal

    /// The app's tile in the pane while it is removed: there for the exact list, folded away once it moves.
    @ViewBuilder private var foldingTile: some View {
        if let a = model.removing {
            let folded: Bool = { if case .confirming = model.step { return false }; return true }()
            HStack {
                AppTile(app: a, side: AppTile.paneSide, action: nil)
                    .scaleEffect(folded && !reduceMotion ? 0.01 : 1, anchor: .center)
                    .opacity(folded ? 0 : 1)
                    .animation(reduceMotion ? .easeOut(duration: Motion.fade) : .spring(duration: 0.28, bounce: 0), value: folded)
                Spacer()
            }
            .frame(height: folded ? 0 : AppTile.paneSide, alignment: .top)
            .clipped()
            .animation(Motion.curve(Motion.glide), value: folded)
        }
    }
}

// MARK: the tile

/// One app as a tile: the category colour of apps, the app's own icon, and where it fits, its name and true size.
/// The tile's side grows with the square root of the true size, so its area follows the size.
struct AppTile: View {
    var app: AppEntry
    var side: CGFloat
    /// When Spotlight saw the app last opened, if it knows. Said by the detail line and VoiceOver.
    var lastUsed: Date? = nil
    var action: (() -> Void)?
    /// The pointer came onto the tile (true) or left it, or the keyboard focused it, or a finger rested on it.
    var hovering: ((Bool) -> Void)? = nil
    @Environment(\.appIcons) private var icons
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.stillHover) private var stillHover
    @State private var hover = false
    @FocusState private var focused: Bool
    @State private var feedback = PressFeedback()

    static let minSide: CGFloat = 64   // off-scale: the smallest tile still shows its icon whole
    static let maxSide: CGFloat = 168  // off-scale: the largest app's tile
    static let paneSide: CGFloat = 112 // off-scale: the tile in the pane while it is removed, with its name
    static let radius: CGFloat = 14    // off-scale: the tile's corner, continuous; the icon's own shape sits inside

    static func side(_ size: Int64, largest: Int64) -> CGFloat {
        guard largest > 0 else { return minSide }
        let f = (Double(max(0, size)) / Double(largest)).squareRoot()
        return (minSide + (maxSide - minSide) * f).rounded()
    }

    /// A quiet tint of the apps colour, so the icons carry the colour (docs/DESIGN.md section 8): a step of the
    /// category toward the window's ground, never a new colour.
    static let fillHex = (Category.mix(Category.apps.0, toward: 0xFFFFFF, 0.86), Category.mix(Category.apps.1, toward: 0x1E1E1E, 0.72))
    static let fill = Tone(fillHex.0, fillHex.1)
    static let label = Tone(Category.label(on: fillHex.0), Category.label(on: fillHex.1))

    var body: some View {
        // Hover, the keyboard's focus or a finger resting on the tile outline it inside its edge. Nothing grows past the
        // tile, so the grid's scroll view never clips it, in the first row and column or the last. The detail line
        // under the grid tells about it.
        let lit = action != nil && (hover || focused || feedback.peeking || (stillHover != nil && stillHover == app.bundle.path))
        let tile = ZStack {
            RoundedRectangle(cornerRadius: Self.radius, style: .continuous).fill(Self.fill)
            VStack(spacing: Space.xxs) {
                if let img = icons.icon(app.bundle) {
                    Image(nsImage: img).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                        .frame(width: iconSide, height: iconSide)
                }
                if side >= 112 {
                    Text(app.bundle.name).font(TypeStyle.medium).lineLimit(1).truncationMode(.tail)
                }
                if side >= 84 {
                    Text(Format.bytes(app.trueSize)).font(TypeStyle.amount)
                }
            }
            .foregroundStyle(Self.label)
            .padding(.horizontal, Space.xs)
        }
        .frame(width: side, height: side)
        .blockHighlight(lit, radius: Self.radius, ink: Self.label)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.detail(app, lastUsed: lastUsed).accessibilityLabel)
        .accessibilityHint(Self.detail(app, lastUsed: lastUsed).accessibilityHelp)
        if let action {
            // A press gives (PressStyle), inward, so it is never clipped either.
            PressButton(feedback: feedback, target: .none, action: action) {
                tile.contentShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
            }
            .focusEffectDisabled()
            .focused($focused)
            .onHover { hover = $0; hovering?($0) }
            .onChange(of: focused) { _, f in hovering?(f) }
            .onChange(of: feedback.peeking) { _, p in hovering?(p) }
            .onDisappear { hovering?(false) }
            .environment(\.pressFilmID, "app-\(app.bundle.path)")
        } else {
            tile
        }
    }

    /// What the detail line and VoiceOver say about an app: its name, its true size, and when it was last opened
    /// only when Spotlight knows.
    static func detail(_ app: AppEntry, lastUsed: Date?) -> DetailInfo {
        DetailInfo(id: app.bundle.path, name: app.bundle.name, kind: "App",
                   sentence: lastUsed.map { "Last opened \(Format.day($0))." }, size: Format.bytes(app.trueSize),
                   chip: Tone(Category.fill(.apps, step: 0, dark: false), Category.fill(.apps, step: 0, dark: true)))
    }

    private var iconSide: CGFloat {
        side >= 112 ? side * 0.56 : side >= 84 ? side * 0.56 : side * 0.74
    }
}

/// The detail line under the Apps grid.
struct AppsDetailLine: View {
    var model: AppsModel

    var body: some View {
        let app = model.hovered.flatMap { p in model.apps.first { $0.bundle.path == p } }
        DetailLine(info: app.map { AppTile.detail($0, lastUsed: model.lastUsed[$0.bundle.path]) },
                   hint: "Point at an app to see what it is")
    }
}

/// Tiles in rows, largest first, each row as full as it fits. Rows align at the top.
struct AppsGridLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 800
        let rows = Self.rows(subviews.map { $0.sizeThatFits(.unspecified) }, width: width, spacing: spacing)
        let h = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: width, height: h)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        var y = bounds.minY
        for row in Self.rows(sizes, width: bounds.width, spacing: spacing) {
            var x = bounds.minX
            for i in row.items {
                subviews[i].place(at: CGPoint(x: x.rounded(), y: y.rounded()), proposal: ProposedViewSize(sizes[i]))
                x += sizes[i].width + spacing
            }
            y += row.height + spacing
        }
    }

    struct Row { var items: [Int]; var height: CGFloat }

    /// The largest tile at its greatest: past this an icon is larger than it is drawn sharp.
    static let fillCap: CGFloat = 420 // off-scale: the largest tile when few apps fill a large window

    /// How much to scale every tile so the grid fills `room` as fully as it can: the largest scale, from 1 up to the
    /// cap, at which the rows still fit its height. Tiles keep their ratios, so each still shows its true size.
    static func fill(_ sides: [CGFloat], in room: CGSize, spacing: CGFloat) -> CGFloat {
        guard let top = sides.max(), top > 0, room.width > 0, room.height > 0 else { return 1 }
        func height(_ k: CGFloat) -> CGFloat {
            let rs = rows(sides.map { CGSize(width: $0 * k, height: $0 * k) }, width: room.width, spacing: spacing)
            return rs.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, rs.count - 1))
        }
        let most = max(1, fillCap / top)
        if height(1) > room.height { return 1 }
        if height(most) <= room.height && sides.allSatisfy({ $0 * most <= room.width }) { return most }
        var lo: CGFloat = 1, hi = most
        for _ in 0..<24 {
            let mid = (lo + hi) / 2
            if height(mid) <= room.height && top * mid <= room.width { lo = mid } else { hi = mid }
        }
        return lo
    }

    static func rows(_ sizes: [CGSize], width: CGFloat, spacing: CGFloat) -> [Row] {
        var out: [Row] = []
        var cur = Row(items: [], height: 0)
        var x: CGFloat = 0
        for (i, s) in sizes.enumerated() {
            if !cur.items.isEmpty && x + s.width > width {
                out.append(cur); cur = Row(items: [], height: 0); x = 0
            }
            cur.items.append(i); cur.height = max(cur.height, s.height); x += s.width + spacing
        }
        if !cur.items.isEmpty { out.append(cur) }
        return out
    }
}

/// A quiet search field.
struct SearchField: View {
    @Binding var text: String
    /// Command-F: true puts the cursor in the field, which sets it back.
    var wantsFocus: Binding<Bool> = .constant(false)
    @Environment(\.live) private var live
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: Space.xxs) {
            Icon(.search, size: TypeStyle.bodySize).frame(width: 16).foregroundStyle(Palette.secondaryText) // off-scale: the width the symbol took
            if live {
                TextField("Search apps", text: $text).textFieldStyle(.plain).font(TypeStyle.body)
                    .focused($focused)
                    .onChange(of: wantsFocus.wrappedValue, initial: true) { _, want in
                        if want { focused = true; wantsFocus.wrappedValue = false }
                    }
            } else {
                // An AppKit text field does not draw off screen; the renders show its placeholder.
                Text(text.isEmpty ? "Search apps" : text).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, Space.s)
        .frame(width: 220, height: Size.control) // off-scale: the field's width
        .background(Capsule().fill(Palette.box)) // a pill: the corner rule's pill exception
    }
}

// MARK: an app's page

/// One app, as a state of the pane: what it is, its parts with sizes and the evidence for each, what is ticked,
/// and "Remove".
struct AppPage: View {
    var model: AppsModel
    var app: AppEntry
    @Environment(\.appIcons) private var icons

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            HStack(alignment: .center, spacing: Space.m) {
                if let img = icons.icon(app.bundle) {
                    Image(nsImage: img).resizable().frame(width: 64, height: 64) // off-scale: the app's icon at page size
                }
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(app.bundle.name).font(TypeStyle.heading).foregroundStyle(Palette.text)
                    Text(facts).font(TypeStyle.body).foregroundStyle(Palette.secondaryText).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if let line = model.backgroundLine(app) {
                        Text(line).font(TypeStyle.body).foregroundStyle(Palette.text)
                    }
                }
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                    Text(Format.bytes(app.notRemovable == nil ? model.tickedFrees : app.trueSize)).font(TypeStyle.figure)
                    // "can go" when a local snapshot holds part of it, as Junk's total: each part's line says what comes at once.
                    Text(app.notRemovable == nil ? "\(model.tickedLater > 0 ? "can go" : "frees"), of \(Format.bytes(app.trueSize)) with what belongs to it" : "with what belongs to it")
                        .font(TypeStyle.amount).foregroundStyle(Palette.secondaryText)
                }
                // The app and what belongs to it, part by part, largest first; what is ticked fills in.
                ShareBar(parts: app.parts.filter { $0.evidence != .nameHint }.map {
                    ShareBar.Part(id: $0.id, bytes: $0.allocated, chosen: model.ticked.contains($0.id) ? $0.allocated : 0)
                }, rest: AppTile.fill)
                if let why = app.notRemovable {
                    Text(why).font(TypeStyle.body).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
                }
                if let m = model.message { Text(m).font(TypeStyle.body).foregroundStyle(Palette.secondaryText) }
            }
            Box {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(app.parts) { p in
                        PartRow(part: p, ticked: model.ticked.contains(p.id), frees: model.upTo(p), home: model.home,
                                freesNote: model.freesNote(p), reveal: { model.services.reveal($0) }, appRefusal: app.notRemovable) { model.toggle(p) }
                    }
                }
                .tickList(ids: { app.parts.map(\.id) }, isTicked: { model.ticked.contains($0) },
                          canTick: { id in app.parts.first { $0.id == id }?.removable == true },
                          toggle: { id in if let p = app.parts.first(where: { $0.id == id }) { model.toggle(p) } })
            }
        }
    }

    private var facts: String {
        var f: [String] = []
        if let v = app.bundle.version { f.append("Version \(v)") }
        if app.bundle.fromAppStore { f.append("from the App Store") }
        else if let t = app.bundle.teamId { f.append("signed by team \(t)") }
        else { f.append("no developer signature") }
        f.append("in \(Format.folder(app.bundle.path, home: model.home))")
        if let d = model.lastUsed[app.bundle.path] { f.append("last opened \(Format.day(d))") }
        return f.joined(separator: ", ")
    }
}

/// An app page's buttons, anchored at the bottom of the page.
struct AppPageButtons: View {
    var model: AppsModel
    var app: AppEntry

    var body: some View {
        QuietButton(title: "Back") { model.closePage() }
        // oort clean never quits an app: the person quits it, then looks again.
        if app.running { QuietButton(title: "Look again") { Task { await model.scan() } } }
        Spacer()
        FilledButton(title: model.tickedFrees > 0 ? "Remove \(Format.bytes(model.tickedFrees))" : "Remove",
                     enabled: app.notRemovable == nil && !model.ticked.isEmpty) { model.askToRemoveApp() }
            .keyboardShortcut(.defaultAction)
    }
}

/// One part of an app, one compact row: its tick, the set's mark for its kind, its name with how it was tied to the app
/// when the path does not show it, a caution when there is one, its path on one quiet line (whole on hover, and "Copy
/// Path" in the menu), and its size. The whole row ticks it.
struct PartRow: View {
    var part: AppPart
    var ticked: Bool
    var frees: Int64
    var home: String
    /// Why the part frees nothing, when another name of its file stays elsewhere.
    var freesNote: String? = nil
    /// Shows the part in the Finder: from the context menu, and as a quiet button for a folder that only shares the
    /// app's name.
    var reveal: ((String) -> Void)? = nil
    /// Why nothing of this app can be removed, when the app itself is protected.
    var appRefusal: String? = nil
    /// Room left after the size, so it lines up with a row's size that has a chevron after it.
    var trailingGap: CGFloat = 0
    var toggle: () -> Void

    var title: String { part.evidence == .appBundle ? Format.name(part.path) : part.title }

    /// Why the part cannot be ticked. Nil when it can.
    var refusal: String? {
        guard !part.removable else { return nil }
        return part.note ?? appRefusal ?? "oort clean does not remove this part"
    }

    var body: some View {
        let size = Format.bytes(ticked ? frees : part.allocated)
        let place = Format.path(part.path, home: home)
        let why = part.note ?? part.because
        let phrase = PartLook.phrase(part)
        TickRow(id: part.id, state: ticked ? .on : .off, refusal: refusal,
                label: ([title, why] + (freesNote.map { [$0] } ?? []) + [place, size]).joined(separator: ", "), path: part.path,
                reveal: reveal.map { r in { r(part.path) } }, revealButton: part.evidence == .nameHint,
                alignment: .top, toggle: toggle) {
            HStack(alignment: .top, spacing: Space.xs) {
                Icon(PartLook.mark(part), size: TypeStyle.bodySize).foregroundStyle(Palette.secondaryText)
                    .frame(width: Size.icon, height: Self.line)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: Space.xs) {
                        // The evidence beside the name when it fits, under it when the row is narrow; never cut.
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                                Text(title).font(TypeStyle.medium).foregroundStyle(Palette.text)
                                if let phrase { Text(phrase).font(TypeStyle.body).foregroundStyle(Palette.secondaryText) }
                            }
                            .lineLimit(1).fixedSize()
                            VStack(alignment: .leading, spacing: 0) {
                                Text(title).font(TypeStyle.medium).foregroundStyle(Palette.text)
                                if let phrase { Text(phrase).font(TypeStyle.body).foregroundStyle(Palette.secondaryText) }
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: Space.m)
                        Text(size).font(TypeStyle.amount).foregroundStyle(part.removable ? Palette.text : Palette.secondaryText)
                            .frame(minWidth: GroupBar.amountWidth, minHeight: Self.line, alignment: .trailing)
                    }
                    // A caution stays whole and in the text colour: who else uses it, why it is not ticked, a folder
                    // that only shares the app's name, why removing it frees nothing.
                    if let note = part.note {
                        Text(note).font(TypeStyle.body).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
                    }
                    if let freesNote {
                        Text(freesNote).font(TypeStyle.body).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
                    }
                    // The path runs under the size too: one quiet line, cut in the middle so both ends stay.
                    PartLook.path(part.path, home: home).font(TypeStyle.body).lineLimit(1).truncationMode(.middle)
                }
                if trailingGap > 0 { Color.clear.frame(width: trailingGap - Space.xs, height: 1) }
            }
        }
    }

    /// The height of the first line, so the mark and the size sit on it.
    static let line: CGFloat = 16 // off-scale: a 13 pt line
}

// MARK: leftovers

/// Support files of apps that are no longer on this Mac, as a state of the pane: one bar of everything they left,
/// split by app, then one row per removed app, largest first, each opening in place to its parts. Nothing is ticked
/// by default; the empty ticks say so.
struct LeftoversPane: View {
    var model: AppsModel

    /// Under this the total is drawn as what it is, nearly nothing: no headline figure, a thin bar.
    static let small: Int64 = 1 << 20

    var body: some View {
        let list = model.leftovers.sorted { $0.allocated > $1.allocated }
        let names = LeftoverName.names(list)
        let total = model.leftoverBytes
        let small = total < Self.small
        VStack(alignment: .leading, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                    Text(Format.bytes(total)).font(small ? TypeStyle.emphasis : TypeStyle.figure).foregroundStyle(Palette.text)
                    Text("left by \(Format.count(list.count, "removed app", "removed apps"))")
                        .font(small ? TypeStyle.body : TypeStyle.amount).foregroundStyle(Palette.secondaryText)
                }
                ShareBar(parts: list.map { ShareBar.Part(id: $0.id, bytes: $0.allocated, chosen: model.leftoverTickedBytes($0)) },
                         height: small ? Size.thinBar + 2 * Radius.barInset : Size.bar)
                if model.report?.unseen.isEmpty == false {
                    Text("Containers were not looked at: that needs Full Disk Access.").font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                }
            }
            // One list, so the arrows and Command-A reach every part shown.
            Box {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(list) { l in
                        LeftoverRow(model: model, leftover: l, name: names[l.id] ?? l.bundleId, total: total)
                    }
                }
            }
            .tickList(ids: { list.filter(model.leftoverIsOpen).flatMap(\.parts).map(\.id) }, isTicked: { model.leftoverTicked.contains($0) },
                      canTick: { id in list.flatMap(\.parts).first { $0.id == id }?.removable == true },
                      toggle: { id in if let p = list.flatMap(\.parts).first(where: { $0.id == id }) { model.toggleLeftover(p) } })
        }
    }
}

/// The leftovers' buttons, anchored at the bottom of the page.
struct LeftoversButtons: View {
    var model: AppsModel
    var back: () -> Void

    var body: some View {
        QuietButton(title: "Back") { back() }
        Spacer()
        FilledButton(title: model.leftoverTickedFrees > 0 ? "Remove \(Format.bytes(model.leftoverTickedFrees))" : "Remove",
                     enabled: !model.leftoverTicked.isEmpty) { Task { await model.askToRemoveLeftovers() } }
    }
}
