// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The Apps tab: an icon grid where each app's tile is sized by its true size (the app and what belongs to it). It
// opens simple (docs/DESIGN.md section 7): the grid, one headline, one sentence, one filled button when leftovers
// of removed apps were found, and a quiet "Details". Pressing an app opens its page in the same pane; removing it
// shows the exact list, folds its tile away and ends in the result, all states of the pane (section 5).

import AppKit
import CoreText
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
    /// The age of a read saved by an earlier run, in words ("Scanned 2 hours ago."), as the page's sentence.
    var age: String? = nil
    /// The page's Scan before any read: one scan for every tab (`AppModel.scan`). Nil: none offered.
    var scan: (() -> Void)? = nil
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
                AppPageStage(model: model, app: a)
            } else if !paneState.isActive && model.leftoversOpen {
                let back = { withAnimation(Motion.reveal(reduceMotion: reduceMotion)) { model.leftoversOpen = false } }
                LeftoversStage(model: model, back: back)
            } else if !paneState.isActive && model.backgroundOpen {
                if let i = model.openBackgroundItem {
                    BackgroundItemStage(model: model, item: i)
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

    /// The grid on the stage, and a removal's steps around the app's tile. The pane's width says whether "Runs in the
    /// background" has room in the button row (`backgroundInRow`).
    private var stage: some View {
        GeometryReader { g in stage(row: g.size.width - 2 * Space.xxl) }
    }

    private var detailTitle: String { model.detail ? "Hide details" : "Details" }
    private var leftoversTitle: String { "Review leftovers \(Format.bytes(model.leftoverBytes))" }
    /// What removed apps left, offered as the page's filled action; under 1 MB it is a quiet button instead.
    private var leftoversFilled: Bool { !model.leftovers.isEmpty && model.leftoverBytes >= LeftoversPane.small }
    private var leftoversQuiet: Bool { !model.leftovers.isEmpty && model.leftoverBytes < LeftoversPane.small }

    /// "Runs in the background" is in the button row whenever every label of the row fits whole in its width (the owner,
    /// 2026-12-08: "why is this on a different line"): at the row's trailing end, or beside the other quiet buttons when
    /// the filled "Review leftovers" holds that end. Only when the row cannot hold it whole does it sit at the end of the
    /// detail line, so no label is ever cut (2026-12-07, the least window with Details open).
    private func backgroundInRow(_ width: CGFloat) -> Bool {
        let quiet = [detailTitle, "Look again"] + (leftoversQuiet ? [leftoversTitle] : []) + [Self.backgroundTitle]
        return ButtonRowFit.fits(quiet: quiet, filled: leftoversFilled ? leftoversTitle : nil, in: width)
    }

    static let backgroundTitle = "Runs in the background"

    private var backgroundButton: some View {
        QuietButton(title: Self.backgroundTitle) {
            withAnimation(Motion.reveal(reduceMotion: reduceMotion)) { Task { await model.openBackground() } }
        }
        .fixedSize()
    }

    private func stage(row width: CGFloat) -> some View {
        let active = paneState.isActive
        let parts = CleanParts(flow: model, step: model.step, progress: still ?? progress)
        let inRow = model.showsRead && backgroundInRow(width)
        return Stage(title: active ? parts.title : "Apps", figure: active ? parts.figure : figure,
                     sentence: active ? parts.sentence : notScanned ? CanGo.beforeScan : model.report == nil ? nil : age,
                     note: active ? parts.note : nil,
                     noteTone: parts.problem ? Palette.problem : Palette.secondaryText, settle: parts.settle,
                     scan: active ? nil : { [model] in ScanReading.apps(model) }) {
            if active {
                VStack(alignment: .leading, spacing: Space.m) {
                    foldingTile
                    if parts.plan != nil {
                        CleanReviewList(parts: parts)
                    } else {
                        if let m = parts.meter(capacity: capacity) {
                            // Under the tile the meter is the picture: it takes the rest of the room unless a list
                            // shares it. The Map was read before the removal: what left comes out of its band.
                            DiskPicture(capacity: m.capacity, before: m.before, given: max(0, m.after - m.before),
                                        bands: model.bands(bands, rolled: parts.rolled), progress: parts.rolled, after: m.after,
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
                // The tiles fill the room the stage gives it, like the Map and the pile: in size order they are one
                // treemap of the room, each tile's area its share; when they cannot all show their icon that way, or in
                // another order, they are rows of squares that scroll.
                VStack(alignment: .leading, spacing: Space.m) {
                    GeometryReader { g in
                        scroll {
                            VStack(alignment: .leading, spacing: Space.l) {
                                if model.detail && model.showsRead { controls }
                                grid(room: CGSize(width: g.size.width, height: max(StageMetrics.listLeast, g.size.height - detailsHeight)))
                                if model.detail && model.showsRead { details }
                            }
                        }
                    }
                    // The detail line under the tiles: the app pointed at. Its room stays when nothing is. At its end the
                    // quiet "Runs in the background" only when the button row has no room for it whole.
                    // Before a scan its room stays too, so the box sits as on the Overview and Junk.
                    if model.phase == .ready || !model.shown.isEmpty || notScanned {
                        HStack(spacing: Space.l) {
                            if model.shown.isEmpty { Spacer(minLength: 0) } else { AppsDetailLine(model: model) }
                            if model.showsRead && !inRow { backgroundButton }
                        }
                        .frame(height: DetailLineMetrics.height)
                    }
                }
            }
        } quiet: {
            if active {
                CleanQuiet(parts: parts, showList: $showList)
            } else if model.showsRead {
                QuietButton(title: detailTitle) {
                    withAnimation(Motion.reveal(reduceMotion: reduceMotion)) { model.detail.toggle() }
                }
                // The apps read again, on every result, Details open or not; while a read or a removal runs it waits in
                // its place, so the row never moves (2026-12-08). "Look again", the word the app page and a running
                // app's line use.
                lookAgain
                // Under 1 MB what removed apps left is nearly nothing: it is offered quietly, not as the page's action.
                if leftoversQuiet {
                    QuietButton(title: leftoversTitle) {
                        withAnimation(Motion.reveal(reduceMotion: reduceMotion)) { model.leftoversOpen = true }
                    }
                }
                // Beside the other quiet buttons when the filled action holds the row's end, as the Overview orders its
                // own after "Scan again".
                if inRow && leftoversFilled { backgroundButton }
            } else if case .failed = model.phase {
                lookAgain
            }
        } filled: {
            if active {
                CleanFilled(parts: parts)
            } else if notScanned, let scan {
                // Where the page's filled button sits, so it never moves.
                FilledButton(title: "Scan", action: scan)
            } else if leftoversFilled {
                FilledButton(title: leftoversTitle) {
                    withAnimation(Motion.reveal(reduceMotion: reduceMotion)) { model.leftoversOpen = true }
                }
            } else if inRow {
                // No filled action: the row's trailing end, where the page's one action would sit.
                backgroundButton
            }
        }
    }

    private var lookAgain: some View {
        QuietButton(title: "Look again", enabled: model.canLookAgain) { Task { await model.scan() } }
    }

    private func scroll<C: View>(@ViewBuilder _ c: () -> C) -> some View { StageScroll(content: c()) }

    /// What Details puts above and under the tiles, so the tiles leave it room and it shows without a scroll when the
    /// window has the room: the search and order, what was not looked at and Recently removed.
    private var detailsHeight: CGFloat {
        guard model.detail && model.showsRead else { return 0 }
        var h = Size.control + Space.l
        if model.report?.unseen.isEmpty == false { h += Size.row + 2 * Space.s + Space.l }
        if !model.held.isEmpty {
            let entries = model.held.reduce(0) { $0 + $1.entries.count }
            h += Size.textRow + Space.s + 2 * Space.s + CGFloat(entries + model.held.count) * Size.textRow + Space.l
        }
        return h
    }

    // MARK: the tiles

    @ViewBuilder private func grid(room: CGSize) -> some View {
        // An empty stage is still a picture: the calm block fills the room the tiles would.
        let calm = max(StageMetrics.listLeast, room.height)
        switch model.phase {
        case .idle where notScanned:
            StageCalm(symbol: .apps, line: CanGo.Press.apps, blocks: false).frame(height: calm)
        case .idle:
            StageCalm(symbol: .apps, line: "Reading the apps in Applications.").frame(height: calm)
        case .scanning where model.report == nil:
            StageCalm(symbol: .apps, line: "Reading the apps in Applications.").frame(height: calm)
        case .failed(let why):
            StageCalm(symbol: .reload, line: "The apps could not be read. \(why)").frame(height: calm)
        default:
            if model.apps.isEmpty {
                StageCalm(symbol: .apps, line: "No apps in Applications.").frame(height: calm)
            } else if model.shown.isEmpty {
                StageCalm(symbol: .search, line: "No app matches \u{201C}\(model.search.trimmingCharacters(in: .whitespaces))\u{201D}.")
                    .frame(height: calm)
            } else {
                tiles(room: room)
            }
        }
    }

    @ViewBuilder private func tiles(room: CGSize) -> some View {
        // While the first read fills the grid, every tile is one size, in name order, in full rows; once every size is
        // in, the grid settles into size order once. In another order (Details' Name or Least used) the tiles are one
        // size too, in that order: a tile's size then says nothing, and equal tiles read as a list.
        let largest = model.filling ? 0 : model.apps.first?.trueSize ?? 1
        let sides = model.shown.map { AppTile.side(model.filling ? 0 : $0.trueSize, largest: largest) }
        let sizeOrder = !model.filling && (!model.detail || model.sort == .size)
        let laid = !sizeOrder ? AppsTreemap.filling(sides.count, width: room.width, room: room.height, gap: Space.xs)
            : AppsTreemap.layout(sides, in: room, gap: Space.xs, sizeOrder: true)
        if let l = laid {
            ZStack(alignment: .topLeading) {
                ForEach(Array(model.shown.enumerated()), id: \.element.id) { i, a in
                    tile(a, rank: i, width: l.rects[i].width, height: l.rects[i].height)
                        .offset(x: l.rects[i].minX, y: l.rects[i].minY)
                }
            }
            .frame(width: room.width, height: l.height, alignment: .topLeading)
            .animation(Motion.curve(Motion.glide), value: model.shown.map(\.id))
        } else {
            // A room too small for even one row of tiles: squares at their least, in rows that scroll.
            AppsGridLayout(spacing: Space.xs) {
                ForEach(Array(model.shown.enumerated()), id: \.element.id) { i, a in
                    tile(a, rank: i, width: sides[i], height: sides[i])
                }
            }
            .animation(Motion.curve(Motion.glide), value: model.shown.map(\.id))
        }
    }

    private func tile(_ a: AppEntry, rank i: Int, width: CGFloat, height: CGFloat) -> some View {
        // A filling tile is not pressed: its app's parts are not read yet.
        AppTile(app: a, side: width, height: height, reading: model.filling, size: model.knownSize(a), lastUsed: model.lastUsed[a.bundle.path],
                action: model.filling ? nil : { Task { await model.openPage(a) } },
                hovering: { inside in HoverTarget.update(&model.hovered, id: a.bundle.path, inside: inside) })
        .transition(reduceMotion ? .opacity
                    : .scale(scale: 0.2).combined(with: .opacity)
                        .animation(Motion.curve(Motion.glide).delay(SceneMotion.delay(rank: i))))
    }

    /// Nothing read in this run and none asked for: the state before a scan (the owner, 2026-12-07).
    private var notScanned: Bool { model.phase == .idle && !model.readsWhenShown && scan != nil }

    private var figure: StageFigure? {
        // Before a scan, words, as on Junk: no figure of the apps until they are read (the free space is the Overview's).
        if notScanned { return CanGo.notScanned }
        // While the first read runs, before any app is listed, the figure says so, as Junk and the Overview do.
        if model.report == nil && model.phase == .scanning { return StageFigure(text: "Looking\u{2026}", value: 0) }
        if model.report == nil { return StageFigure(text: " ", value: 0) }
        // While the grid fills, no total: a sum of the sizes in so far is not the apps' size.
        if model.filling { return StageFigure(text: "Looking\u{2026}", value: 0) }
        // No apps: words, as Junk's "Nothing left", never a large "Zero KB".
        if model.apps.isEmpty { return StageFigure(text: "No apps", value: 0) }
        return StageFigure(text: Format.bytes(model.total), value: Double(model.total), qualifier: "in \(Format.count(model.apps.count, "app", "apps"))")
    }

    // MARK: details

    private var controls: some View {
        HStack(spacing: Space.xs) {
            SearchField(text: Binding(get: { model.search }, set: { model.search = $0 }),
                        wantsFocus: Binding(get: { model.wantsSearchFocus }, set: { model.wantsSearchFocus = $0 }))
            SortSegments(selection: model.sort) { model.sort = $0 }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var details: some View {
        if let unseen = model.report?.unseen, !unseen.isEmpty {
            // What was not looked at, as one row: a state with its mark and the one control that changes it.
            Box {
                ItemRow(title: "Containers not looked at", detail: "Needs Full Disk Access", detailIsSentence: true) {
                    RowMark(glyph: .privacy)
                } trailing: {
                    QuietButton(title: "Open settings") { model.services.openSettings(Services.fullDiskAccessURL) }
                }
            }
        }
        if !model.held.isEmpty { heldBox }
    }

    private var heldBox: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionHeading(title: "Recently removed") {
                // What can be put back, as "Held now" in Settings; a row that could not finish deleting shows its own size.
                let held = model.held.reduce(0) { $0 + $1.bytes }
                if held > 0 { Text(Format.bytes(held)).font(TypeStyle.amount).foregroundStyle(Palette.secondaryText) }
            }
            if let m = model.message {
                Text(m).font(TypeStyle.body).foregroundStyle(Palette.problem).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Space.m)
            }
            Box {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(model.held) { h in
                        // When a removal is deleted for good, said once for its items; then each item where it was.
                        if !h.entries.isEmpty {
                            HStack(spacing: Space.xs) {
                                ListGroupHeader(mark: .clock, title: "Kept until \(Format.day(h.keepUntil)), then deleted")
                                QuietButton(title: "Free \(Format.bytes(h.bytes)) now") { Task { await model.freeNow(h.folder) } }
                            }
                        }
                        ForEach(h.entries) { e in
                            let name = ReadableName.of(e.originalPath, appURL: model.services.appURL)
                            ItemRow(title: name.name, detail: Format.folder(e.originalPath, home: model.home),
                                    place: Format.path(e.originalPath, home: model.home)) {
                                RowMark(name: name, glyph: e.originalPath.hasSuffix(".app") ? .apps : .folder)
                            } trailing: {
                                Text(Format.bytes(e.allocated)).font(TypeStyle.amount)
                                    .frame(minWidth: GroupBar.amountWidth, alignment: .trailing)
                                QuietButton(title: "Put back") { Task { await model.putBack(h, only: e) } }
                            }
                        }
                        ForEach(h.notDeleted) { e in
                            NotDeletedRow(entry: e, home: model.home, appURL: model.services.appURL, amountWidth: GroupBar.amountWidth,
                                          free: h.freeRow == e.id ? { Task { await model.freeNow(h.folder, onlyNotDeleted: true) } } : nil)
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

/// An app tile as the tests' probe sees it: its frame in window points, whether it shows a size, the name's lines it
/// draws (empty: no name) and the width those lines have.
public struct AppTileSample: Sendable {
    public var name: String
    public var frame: CGRect
    public var showsSize: Bool
    public var lines: [String]
    public var room: CGFloat
}

/// One app as a tile: the category colour of apps, the app's own icon, and where it fits, its name and true size.
/// The tile's side grows with the square root of the true size, so its area follows the size.
struct AppTile: View {
    var app: AppEntry
    /// The tile's width; its height too unless `height` is set (a tile of the treemap).
    var side: CGFloat
    var height: CGFloat? = nil
    /// True while the grid fills (`AppsModel.filling`): the tile shows `size`, nil until that app's size is in.
    var reading = false
    var size: Int64? = nil
    /// When Spotlight saw the app last opened, if it knows. Said by the detail line and VoiceOver.
    var lastUsed: Date? = nil
    var action: (() -> Void)?
    /// The pointer came onto the tile (true) or left it, or the keyboard focused it, or a finger rested on it.
    var hovering: ((Bool) -> Void)? = nil
    @Environment(\.appIcons) private var icons
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.stillHover) private var stillHover
    @Environment(\.stageProbe) private var probe
    @State private var hover = false
    @FocusState private var focused: Bool
    @State private var feedback = PressFeedback()

    static let minSide: CGFloat = 64   // off-scale: the smallest tile still shows its icon whole
    static let maxSide: CGFloat = 168  // off-scale: the largest app's tile
    static let paneSide: CGFloat = 128 // off-scale: the tile in the pane while it is removed, with its name (a 56 pt icon)
    static let radius: CGFloat = 14    // off-scale: the tile's corner, continuous; the icon's own shape sits inside
    static let iconMost: CGFloat = 200 // off-scale: past this an icon is larger than it is drawn sharp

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
            // What a tile says follows from its size alone (`words`): its name and size under its icon, or its icon
            // alone. Every tile that shows words stacks the same three lines, so its icon sits where its neighbours' do:
            // the name on up to two lines, broken between words, each line whole (never cut, the owner 2026-12-07),
            // then the size, and the lines the name did not take at the foot. A name that cannot be set on two whole
            // lines keeps one blank line in its place. While the grid fills the size's line keeps its room until the
            // size is in, so nothing moves. The whole name is in the detail line on hover and in what VoiceOver reads.
            if words == .none {
                icon
            } else {
                let lines = shownLines
                VStack(spacing: Space.xxs) {
                    icon
                    VStack(spacing: 0) {
                        if lines.isEmpty { Text(verbatim: " ").font(TypeStyle.medium).hidden() }
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                            Text(verbatim: l).font(TypeStyle.medium).lineLimit(1).fixedSize()
                        }
                    }
                    VStack(spacing: 0) {
                        sizeLine
                        ForEach(0..<(2 - max(1, lines.count)), id: \.self) { _ in Text(verbatim: " ").font(TypeStyle.medium).hidden() }
                    }
                }
                .padding(.horizontal, Space.xs)
            }
        }
        .foregroundStyle(Self.label)
        .frame(width: side, height: tall)
        .background { if let probe { probeReport(probe) } }
        .blockHighlight(lit, radius: Self.radius, ink: Self.label)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(shownSize == nil ? app.bundle.name : Self.detail(app, lastUsed: lastUsed).accessibilityLabel)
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
    /// only when Spotlight knows. The line shows the app's own icon in the chip's place.
    static func detail(_ app: AppEntry, lastUsed: Date?) -> DetailInfo {
        DetailInfo(id: app.bundle.path, name: app.bundle.name, kind: "App",
                   sentence: lastUsed.map { "Last opened \(Format.day($0))." }, size: Format.bytes(app.trueSize),
                   chip: Tone(Category.fill(.apps, step: 0, dark: false), Category.fill(.apps, step: 0, dark: true)), app: app.bundle)
    }

    private var tall: CGFloat { height ?? side }

    /// Tells the tests' probe what this tile draws. Nothing in the app.
    private func probeReport(_ probe: StageProbe) -> some View {
        let lines = words == .none ? [] : shownLines
        let sample = { (f: CGRect) in
            AppTileSample(name: app.bundle.name, frame: f, showsSize: words != .none, lines: lines, room: Self.nameRoom(width: f.width))
        }
        let id = app.bundle.path
        return Color.clear.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { f in
            MainActor.assumeIsolated { probe.recordAppTile(id, sample(f)) }
        }
    }

    /// What a tile says, by its size alone: its name and size under its icon where the tile has the room for the
    /// icon, two name lines and the size (`nameTall` by `nameWide`), else its icon alone; while the grid fills, the
    /// filling tile's words. A larger tile never says less, and there is no tile that shows a size without the room
    /// for its name (the owner, 2026-12-08: "why do only some apps have names"; before, tiles 72 to 112 pt high showed
    /// their size and no name, and whole rows a few points lower than the next lost every name).
    enum Words { case nameAndSize, none, filling }

    nonisolated static func words(width: CGFloat, height: CGFloat) -> Words {
        height >= nameTall && width >= nameWide ? .nameAndSize : .none
    }

    private var words: Words { reading ? .filling : Self.words(width: side, height: tall) }

    /// The least tile that carries its name and size: an icon of at least 48 pt, two name lines and the size line.
    static let nameTall: CGFloat = 120 // off-scale
    /// The least width for a name: a room of 112 pt, about fifteen letters a line, so names of three and four words
    /// still set on two lines.
    static let nameWide: CGFloat = 128 // off-scale

    /// The icon of a tile while the grid fills: one size, leaving two name lines and the size line their room.
    static let fillingIcon: CGFloat = 64 // off-scale

    /// A line of words under the icon, with its gap.
    static let line: CGFloat = 20 // off-scale

    /// The size the tile shows: final, or nil while the grid fills and it is not in yet.
    private var shownSize: Int64? { reading ? size : app.trueSize }

    /// The size never wraps: one line, whole. While it is not in, its line keeps its room empty, so nothing moves
    /// when it arrives.
    @ViewBuilder private var sizeLine: some View {
        if let b = shownSize {
            Text(Format.bytes(b)).font(TypeStyle.amount).monospacedDigit().lineLimit(1).fixedSize()
        } else {
            Text(verbatim: " ").font(TypeStyle.amount).hidden()
        }
    }

    /// The name's lines this tile draws: its name on up to two whole lines of the tile's room, or none when it does
    /// not fit them.
    private var shownLines: [String] { Self.nameLines(app.bundle.name, room: Self.nameRoom(width: side)) ?? [] }

    /// The width a tile gives its name's lines: across the tile under the icon, less its padding.
    nonisolated static func nameRoom(width: CGFloat) -> CGFloat { width - 2 * Space.xs }

    /// A name set on at most two lines of `room`, broken between words, each line whole: the lines, or nil when it
    /// does not fit (a word wider than the room, or more than two lines). Every tile with words has the height for two
    /// lines; the lines are drawn as given, so the view never cuts or wraps them again.
    @MainActor static func nameLines(_ name: String, room: CGFloat) -> [String]? {
        var lines: [String] = []
        var line = ""
        for word in name.split(separator: " ", omittingEmptySubsequences: true).map(String.init) {
            guard nameWidth(word) <= room else { return nil }
            let joined = line.isEmpty ? word : line + " " + word
            if nameWidth(joined) <= room { line = joined; continue }
            lines.append(line)
            line = word
        }
        if !line.isEmpty { lines.append(line) }
        return lines.isEmpty || lines.count > 2 ? nil : lines
    }

    @MainActor private static var widths: [String: CGFloat] = [:]

    /// A name's width in the tile's face (`TextFace.medium`), from the face's own metrics, rounded up.
    @MainActor static func nameWidth(_ name: String) -> CGFloat {
        if let w = widths[name] { return w }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: name, attributes: [.font: TextFace.medium.ctFont]))
        let w = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)).rounded(.up)
        widths[name] = w
        return w
    }

    @ViewBuilder private var icon: some View {
        if let img = icons.icon(app.bundle) {
            Image(nsImage: img).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                .frame(width: iconSide, height: iconSide)
        }
    }

    /// The icon takes a share of the tile, more of it when no words are under it, and leaves the words under it their
    /// lines. Under words it follows the tile's height alone (its width only caps it), so the tiles of one row have one
    /// icon and their names start on one line.
    private var iconSide: CGFloat {
        let short = min(side, tall)
        // Under the icon: three lines of words with their two gaps (`line` holds a line and a gap), and the padding.
        let words = tall - 3 * Self.line + Space.xxs - 2 * Space.xs
        switch self.words {
        case .filling: return min(Self.fillingIcon, short * 0.56).rounded()
        case .nameAndSize: return min(Self.iconMost, tall * 0.56, words, side - 2 * Space.xs).rounded()
        case .none: return min(Self.iconMost, short * 0.74).rounded()
        }
    }
}

/// The detail line under the Apps grid.
struct AppsDetailLine: View {
    var model: AppsModel

    var body: some View {
        let app = model.hovered.flatMap { p in model.apps.first { $0.bundle.path == p } }
        DetailLine(info: app.map { AppTile.detail($0, lastUsed: model.lastUsed[$0.bundle.path]) }, hint: nil)
    }
}

/// Tiles in rows, largest first, each row as full as it fits. Rows align at the top.
struct AppsGridLayout: Layout {
    var spacing: CGFloat
    /// Between rows; the same as between items unless set.
    var lineSpacing: CGFloat? = nil

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 800
        let rows = Self.rows(subviews.map { $0.sizeThatFits(.unspecified) }, width: width, spacing: spacing)
        let h = rows.reduce(0) { $0 + $1.height } + (lineSpacing ?? spacing) * CGFloat(max(0, rows.count - 1))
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
            y += row.height + (lineSpacing ?? spacing)
        }
    }

    struct Row { var items: [Int]; var height: CGFloat }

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
        TextLine(face: .body) {
            MarkGlyph(icon: .search, face: .body, tone: Palette.secondaryText).markBeside(.body)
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

/// The tiles fill the room: each tile's area its share of the tiles' areas (the same areas the rows of squares give
/// them). In size order the squarified treemap, strips across or along the room, and full rows are tried; in another
/// order, full rows that read in that order. The layout whose most stretched tile is the least stretched is drawn.
/// A layout is drawn only when every tile in it has the room for its name and size (`AppTile.nameTall` by
/// `AppTile.nameWide`); when none of the room has that, full rows run past the room's foot and scroll, each row tall
/// enough for a name.
enum AppsTreemap {
    /// A tile longer than `stretch` times its width does not read as an app's tile.
    static let stretch: CGFloat = 4 // off-scale
    /// The rows that scroll: about this high, as high as the filling grid's tiles, so the grid settles into rows of
    /// the height it filled in.
    static let scrollRow: CGFloat = 136 // off-scale
    /// Rows that scroll may run this much higher, each in turn, when no breaks keep the rows near `scrollRow`.
    static let scrollRows: [CGFloat] = [1, 1.12, 1.24, 1.4] // off-scale
    /// In rows that scroll, the least app's tile is as wide as a name needs, and each point of a larger app's side
    /// adds this much width.
    static let scrollGrowth: CGFloat = 1.25 // off-scale

    /// The tiles' frames and the height they take: the room's when they fill it, more when they scroll.
    static func layout(_ sides: [CGFloat], in room: CGSize, gap: CGFloat, sizeOrder: Bool) -> (rects: [CGRect], height: CGFloat)? {
        guard !sides.isEmpty, room.width >= AppTile.minSide, room.height >= AppTile.minSide else { return nil }
        let areas = sides.map { Double($0 * $0) }
        let bounds = CGRect(origin: .zero, size: room)
        var choices: [[CGRect]] = sizeOrder ? [PileLayout.squarify(areas, in: bounds, gap: gap)] : []
        for count in 1...min(areas.count, 8) {
            if sizeOrder {
                choices.append(strips(areas, count: count, across: true, in: bounds, gap: gap))
                choices.append(strips(areas, count: count, across: false, in: bounds, gap: gap))
            }
            // Full rows about a `count`th of the room high; together they are exactly as high as the room.
            let scale = Double(room.width * room.height) / areas.reduce(0, +)
            choices.append(fullRows(areas.map { $0 * scale }, rowHeight: Double(room.height) / Double(count), in: bounds, gap: gap).rects)
        }
        if let best = choices.filter(reads).min(by: { worst($0) < worst($1) }) { return (best, room.height) }
        // Rows as wide as the room that scroll. Here a tile's width grows with its side, not its area, so a small app and
        // a large one fit in one row and both read; larger apps still come first and larger. The narrowest tile is as
        // wide as a name needs, and every row at least as high.
        for k in scrollRows {
            let h = Double(scrollRow * k)
            let widths = sides.map { Double((AppTile.nameWide + gap + max(0, $0 - AppTile.minSide) * scrollGrowth) * k) }
            if let rows = justifiedRows(widths, rowHeight: h, gap: gap, width: room.width), reads(rows.rects) {
                return (rows.rects, max(room.height, rows.height))
            }
        }
        return nil
    }

    /// The grid while the first read fills it: tiles of one size, as many to a row as fit at `fillingWidth`, each
    /// `fillingHeight` high, in the apps' order. Each has room for its icon, a name on two lines and the size line.
    static let fillingWidth: CGFloat = 136 // off-scale: two lines of about fifteen letters each
    static let fillingHeight: CGFloat = 136 // off-scale: the icon, two name lines and the size line
    static func filling(_ count: Int, width: CGFloat, room: CGFloat, gap: CGFloat) -> (rects: [CGRect], height: CGFloat)? {
        guard count > 0, width >= AppTile.minSide else { return nil }
        let columns = max(1, Int((width + gap) / (fillingWidth + gap)))
        let w = (width - gap * CGFloat(columns - 1)) / CGFloat(columns)
        let h = fillingHeight
        let rects = (0..<count).map { i in
            CGRect(x: CGFloat(i % columns) * (w + gap), y: CGFloat(i / columns) * (h + gap), width: w, height: h)
        }
        let rows = (count + columns - 1) / columns
        return (rects, max(room, CGFloat(rows) * h + CGFloat(rows - 1) * gap))
    }

    /// Every tile has the room for its icon, its name and its size, and none is stretched past `stretch`.
    static func reads(_ rects: [CGRect]) -> Bool {
        rects.allSatisfy { AppTile.words(width: $0.width, height: $0.height) == .nameAndSize } && worst(rects) <= stretch
    }

    /// Rows as wide as the room, in order, that scroll: each tile `widths` wide at the height `h`, then each row scaled
    /// to the room's width with its tiles' areas kept, so a row of more tiles is higher. The breaks are chosen together,
    /// as a justified gallery sets its rows, so every row is as near `h` as it can be and none leaves a tile lower or
    /// narrower than a name needs (before, rows were closed one by one and some came out a few points too low, so whole
    /// rows lost their names). A last row that does not fill the room keeps `h` and its tiles' own widths. Nil when no
    /// breaks give every row that room.
    static func justifiedRows(_ widths: [Double], rowHeight h: Double, gap: CGFloat, width: CGFloat) -> (rects: [CGRect], height: CGFloat)? {
        let n = widths.count, w = Double(width)
        guard n > 0, w > 0 else { return nil }
        let leastHigh = Double(AppTile.nameTall + gap), leastWide = Double(AppTile.nameWide + gap)
        // best[j]: the least cost of the first j tiles in rows; from[j]: where the last of those rows starts.
        var best = [Double](repeating: .infinity, count: n + 1), from = [Int](repeating: -1, count: n + 1)
        best[0] = 0
        for i in 0..<n where best[i] < .infinity {
            var sum = 0.0, narrowest = Double.infinity
            for j in i..<n {
                sum += widths[j]
                narrowest = min(narrowest, widths[j])
                let rh = h * sum / w
                if rh > 2 * h { break }
                let cost: Double
                if j == n - 1 && sum <= w {
                    cost = 0
                } else if rh >= leastHigh && narrowest * w / sum >= leastWide {
                    cost = (rh - h) * (rh - h)
                } else {
                    continue
                }
                if best[i] + cost < best[j + 1] { best[j + 1] = best[i] + cost; from[j + 1] = i }
            }
        }
        guard best[n] < .infinity else { return nil }
        var ends: [Int] = []
        var k = n
        while k > 0 { ends.append(k); k = from[k] }
        var out = [CGRect](repeating: .zero, count: n)
        var y = 0.0, start = 0
        for end in ends.reversed() {
            let sum = widths[start..<end].reduce(0, +)
            let ragged = end == n && sum <= w
            let rh = ragged ? h : h * sum / w
            var x = 0.0
            for i in start..<end {
                let tw = ragged ? widths[i] : widths[i] * w / sum
                out[i] = CGRect(x: x, y: y, width: tw, height: rh)
                x += tw
            }
            y += rh
            start = end
        }
        let bottom = CGFloat(y)
        return (inset(out, in: CGRect(x: 0, y: 0, width: width, height: bottom), gap: gap), bottom)
    }

    /// The areas in order, in rows as wide as `r`: a row takes tiles while it would be about `rowHeight` high, and is
    /// then as high as its tiles' areas over the width, so every row is full. Returns the frames and their height.
    static func fullRows(_ areas: [Double], rowHeight h: Double, in r: CGRect, gap: CGFloat) -> (rects: [CGRect], height: CGFloat) {
        let w = Double(r.width)
        guard w > 0, h > 0 else { return (areas.map { _ in .zero }, 0) }
        var groups: [[Int]] = []
        var current: [Int] = [], sum = 0.0
        for i in areas.indices {
            let with = sum + areas[i]
            if !current.isEmpty && with / w > h {
                // Close the row with this tile or before it, whichever leaves its height nearer the aim, and never
                // much higher than it: a higher row makes its narrow tiles narrower.
                if abs(with / w - h) < abs(sum / w - h) && with / w <= h * 1.15 {
                    current.append(i); groups.append(current); current = []; sum = 0
                } else {
                    groups.append(current); current = [i]; sum = areas[i]
                }
                continue
            }
            current.append(i); sum = with
        }
        if !current.isEmpty { groups.append(current) }
        var out = [CGRect](repeating: .zero, count: areas.count)
        var y = Double(r.minY)
        for (n, g) in groups.enumerated() {
            let rowSum = g.reduce(0) { $0 + areas[$1] }
            // A last row much lower than the aim keeps the aim's height and its tiles' own widths, from the left,
            // rather than stretch thin across the width.
            let rh = n == groups.count - 1 && groups.count > 1 && rowSum / w < h * 0.6 ? h : rowSum / w
            var x = Double(r.minX)
            for i in g {
                let tw = areas[i] / rh
                out[i] = CGRect(x: x, y: y, width: tw, height: rh)
                x += tw
            }
            y += rh
        }
        let bottom = CGFloat(y)
        return (inset(out, in: CGRect(x: r.minX, y: r.minY, width: r.width, height: bottom - r.minY), gap: gap), bottom - r.minY)
    }

    /// The areas in `count` strips of about equal area, in order: rows when `across`, else columns. Each strip's
    /// thickness and each tile's length follow their areas.
    static func strips(_ areas: [Double], count: Int, across: Bool, in r: CGRect, gap: CGFloat) -> [CGRect] {
        let total = areas.reduce(0, +)
        guard total > 0 else { return areas.map { _ in .zero } }
        // Contiguous groups, each closed once it reaches its share; every group keeps at least one area.
        var groups: [[Int]] = []
        var current: [Int] = [], sum = 0.0
        for i in areas.indices {
            current.append(i); sum += areas[i]
            let left = areas.count - i - 1, groupsLeft = count - groups.count - 1
            if groupsLeft > 0 && (sum >= total * Double(groups.count + 1) / Double(count) || left == groupsLeft) {
                groups.append(current); current = []
            }
        }
        if !current.isEmpty { groups.append(current) }
        let long = across ? r.width : r.height, thick = across ? r.height : r.width
        var out = [CGRect](repeating: .zero, count: areas.count)
        var at = 0.0
        for g in groups {
            let gs = g.reduce(0) { $0 + areas[$1] }
            let t = thick * CGFloat(gs / total)
            var along = 0.0
            for i in g {
                let l = long * CGFloat(areas[i] / gs)
                out[i] = across ? CGRect(x: along, y: at, width: l, height: t) : CGRect(x: at, y: along, width: t, height: l)
                along += l
            }
            at += t
        }
        return inset(out, in: r, gap: gap)
    }

    /// The gap: each tile gives half of it on every inner side; edges on whole points.
    static func inset(_ rects: [CGRect], in r: CGRect, gap: CGFloat) -> [CGRect] {
        rects.map { b in
            var g = b
            if b.minX > r.minX + 0.5 { g.origin.x += gap / 2; g.size.width -= gap / 2 }
            if b.maxX < r.maxX - 0.5 { g.size.width -= gap / 2 }
            if b.minY > r.minY + 0.5 { g.origin.y += gap / 2; g.size.height -= gap / 2 }
            if b.maxY < r.maxY - 0.5 { g.size.height -= gap / 2 }
            return CGRect(x: g.minX.rounded(), y: g.minY.rounded(), width: max(0, g.width.rounded()), height: max(0, g.height.rounded()))
        }
    }

    /// How stretched the most stretched tile is: its long side over its short side.
    static func worst(_ rects: [CGRect]) -> CGFloat {
        rects.map { max($0.width, $0.height) / max(1, min($0.width, $0.height)) }.max() ?? .infinity
    }
}

/// The order of the tiles in Details: one segmented control, the chosen order raised. Pills (the corner rule's pill
/// exception), the inner ones concentric with the track.
struct SortSegments: View {
    var selection: AppsModel.Sort
    var choose: (AppsModel.Sort) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppsModel.Sort.allCases, id: \.self) { s in
                SortSegment(title: Self.title(s), on: selection == s) { choose(s) }
                    .help(Self.help(s))
            }
        }
        .padding(Self.inset)
        .frame(height: Size.control)
        .background(Capsule().fill(Palette.box))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Order")
    }

    static let inset: CGFloat = 2 // off-scale: the raised segment inside the track

    static func title(_ s: AppsModel.Sort) -> String {
        switch s {
        case .size: "Largest"
        case .name: "Name"
        case .lastUsed: "Least used"
        }
    }

    /// Where an order's figures come from, on hover.
    static func help(_ s: AppsModel.Sort) -> String {
        switch s {
        case .size: "Largest first, with what belongs to each app"
        case .name: "By name"
        case .lastUsed: "Least recently opened first, by the date Spotlight records. Missing when Spotlight is off for the disk or never saw the app open."
        }
    }
}

private struct SortSegment: View {
    var title: String
    var on: Bool
    var action: () -> Void
    @State private var hover = false

    var body: some View {
        PressButton(action: action) {
            // One weight for both states, so choosing an order moves nothing.
            Text(title).font(TypeStyle.medium)
                .foregroundStyle(on ? Palette.text : Palette.secondaryText)
                .padding(.horizontal, Space.s)
                .frame(height: Size.control - 2 * SortSegments.inset)
                .background {
                    Capsule().fill(on ? Palette.quietFillBox : Palette.hoverPlate).opacity(on || hover ? 1 : 0)
                        .overlay(Capsule().strokeBorder(Palette.quietEdgeBox, lineWidth: 1).opacity(on ? 1 : 0))
                        .shadow(color: Palette.quietShadow.color(.light).opacity(on ? 1 : 0), radius: 1, y: 1)
                }
                .animation(Motion.curve(Motion.hover), value: hover)
                .contentShape(Capsule())
        }
        .focusEffectDisabled()
        .onHover { hover = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: an app's page

/// One app, as a state of the pane on the stage: its icon and name as the title, what removing the ticked parts frees
/// as the figure, its facts as quiet marks, one bar of its parts, the parts, "Back" and "Remove".
struct AppPageStage: View {
    var model: AppsModel
    var app: AppEntry
    @Environment(\.appIcons) private var icons

    var body: some View {
        let frees = app.notRemovable == nil ? model.tickedShown : app.trueSize
        // "can go" when a local snapshot holds part of it, as Junk's total: each part's line says what comes at once.
        let verb = app.notRemovable != nil ? "with what belongs to it" : model.tickedLater > 0 ? "can go" : "frees"
        Stage(title: app.bundle.name, figure: StageFigure(text: Format.bytes(frees), value: Double(frees), qualifier: verb),
              sentence: nil, titleImage: icons.icon(app.bundle).map { Image(nsImage: $0) }) {
            AppPage(model: model, app: app)
        } quiet: {
            QuietButton(title: "Back") { model.closePage() }
            // oort clean never quits an app: the person quits it, then looks again.
            if app.running { QuietButton(title: "Look again") { Task { await model.scan() } } }
        } filled: {
            FilledButton(title: app.notRemovable == nil && model.tickedShown > 0 ? "Remove \(Format.bytes(model.tickedShown))" : "Remove",
                         enabled: app.notRemovable == nil && !model.ticked.isEmpty) { model.askToRemoveApp() }
        }
    }
}

/// An app page's picture: the app's facts as marks, the bar of its parts, why nothing of it can go when that is so,
/// and its parts, one row each, in a list that scrolls on its own.
struct AppPage: View {
    var model: AppsModel
    var app: AppEntry

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            AppsGridLayout(spacing: Space.m, lineSpacing: Space.xxs) {
                ForEach(marks, id: \.text) { m in AppMark(mark: m) }
            }
            // The app and what belongs to it, part by part in the order of the list, as one calm bar; what is ticked fills in.
            // The list under it keeps the rest of the room and scrolls past that.
            BlockRow(items: app.parts.filter { $0.evidence != .nameHint }.map {
                BlockRow.Item(id: $0.id, bytes: $0.allocated, chosen: chosen($0) ? $0.allocated : 0,
                              mark: PartLook.mark($0), name: PartRow.name($0))
            })
            .frame(height: BlockRow.height)
            // Why nothing of it can go (Apple's, running, protected): the caution in the text colour, with its mark.
            if let why = app.notRemovable {
                MarkText(.attention, face: .body, tone: Palette.text) {
                    Text(why).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let m = model.message { Text(m).font(TypeStyle.body).foregroundStyle(Palette.secondaryText) }
            StageScroll(content: self.list)
        }
    }

    private var list: some View {
        // No bar on each row: the bar above already splits the app by its parts, and a caution needs the room.
        Box {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(app.parts) { p in
                    PartRow(part: p, ticked: chosen(p), frees: model.upTo(p), home: model.home,
                            freesNote: model.freesNote(p), reveal: { model.services.reveal($0) }, appRefusal: app.notRemovable) { model.toggle(p) }
                }
            }
            .tickList(ids: { app.parts.map(\.id) }, isTicked: { id in app.notRemovable == nil && model.ticked.contains(id) },
                      canTick: { id in app.notRemovable == nil && app.parts.first { $0.id == id }?.removable == true },
                      toggle: { id in if let p = app.parts.first(where: { $0.id == id }) { model.toggle(p) } })
        }
    }

    /// A part shows as chosen only when it is ticked and the app can be removed: an app oort clean leaves alone
    /// (Apple's, running, protected) shows nothing chosen, its bar and rows in the colour of what stays.
    private func chosen(_ p: AppPart) -> Bool { app.notRemovable == nil && model.ticked.contains(p.id) }

    /// What the app is, as marks: its version, who signed it, where it is, when it was last opened, and whether it
    /// starts at login or runs in the background. Each says the rest on hover.
    private var marks: [AppMark.Mark] {
        var out: [AppMark.Mark] = []
        if let v = app.bundle.version { out.append(.init(icon: .info, text: "Version \(v)", help: "Version \(v)")) }
        if app.bundle.fromAppStore {
            out.append(.init(icon: .download, text: "App Store", help: "From the App Store"))
        } else if let t = app.bundle.teamId {
            out.append(.init(icon: .key, text: t, help: "Signed by team \(t)"))
        } else {
            out.append(.init(icon: .attention, text: "Not signed", help: "No developer signature"))
        }
        let folder = Format.folder(app.bundle.path, home: model.home)
        out.append(.init(icon: .folder, text: folder, help: Format.path(app.bundle.path, home: model.home)))
        if let d = model.lastUsed[app.bundle.path] { out.append(.init(icon: .clock, text: "Opened \(Format.day(d))", help: "Last opened \(Format.day(d))")) }
        // The clock: the mark the part's row and the background page give what starts by itself.
        if let line = model.backgroundLine(app) { out.append(.init(icon: .clock, text: line, help: line, strong: true)) }
        return out
    }
}

/// One fact of an app: a mark of the set and a few words, quiet; the whole fact on hover.
struct AppMark: View {
    struct Mark: Equatable {
        var icon: OortIcon
        var text: String
        var help: String
        /// Said in the text colour: what the app does by itself (it starts at login).
        var strong = false
    }
    var mark: Mark

    var body: some View {
        MarkText(mark.icon, face: .body) {
            Text(mark.text).lineLimit(1)
        }
        .foregroundStyle(mark.strong ? Palette.text : Palette.secondaryText)
        .frame(height: Size.textRow - Space.xxs)
        .help(mark.help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(mark.help)
    }
}

/// One part of an app, on the shared one-line row (`ItemRow`): its tick, the set's mark for its kind, its name, a
/// caution in the text colour when there is one (who else uses it, why it is not ticked, why removing it frees
/// nothing) or else how it was tied to the app where its path does not show it, a share bar where sizes differ, and
/// its size. Its path shows in the quiet spot on hover, whole in the tooltip, with "Copy Path" in the menu. A folder
/// that only shares the app's name is marked as such, never ticked, and keeps "Show in Finder" at its end. The whole
/// row ticks it.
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
    /// The list's largest part, when the list draws share bars.
    var largest: Int64? = nil
    /// Room left after the size, so it lines up with a row's size that has a chevron after it.
    var trailingGap: CGFloat = 0
    var toggle: () -> Void

    var title: String { Self.name(part) }
    /// A part's name: the app's own file name for the app itself, else what the rule calls it.
    static func name(_ part: AppPart) -> String { part.evidence == .appBundle ? Format.name(part.path) : part.title }
    var hint: Bool { part.evidence == .nameHint }

    /// Why the part cannot be ticked. Nil when it can.
    var refusal: String? {
        guard !part.removable else { return nil }
        return part.note ?? appRefusal ?? "oort clean does not remove this part"
    }

    /// The row's quiet words and whether they are a caution (said in the text colour).
    var words: (text: String?, caution: Bool) {
        if hint { return ("May belong", true) }
        if let n = part.note ?? freesNote { return (n, true) }
        return (PartLook.phrase(part), false)
    }

    var body: some View {
        let shown = ticked ? frees : part.allocated
        let size = Format.bytes(shown)
        let place = Format.path(part.path, home: home)
        let why = part.note ?? part.because
        let w = words
        TickRow(id: part.id, state: ticked ? .on : .off, refusal: refusal,
                label: ([title, why] + (freesNote.map { [$0] } ?? []) + [place, size]).joined(separator: ", "), path: part.path,
                reveal: reveal.map { r in { r(part.path) } }, revealButton: hint, toggle: toggle) {
            ItemRow(title: title, detail: w.text, detailTone: w.caution ? Palette.text : Palette.secondaryText, detailIsSentence: true,
                    place: place, share: largest.map { RowShare(bytes: part.allocated, chosen: ticked ? part.allocated : 0, largest: $0) }) {
                RowMark(glyph: hint ? .unknown : PartLook.mark(part))
            } trailing: {
                Text(size).font(TypeStyle.amount).foregroundStyle(part.removable ? Palette.text : Palette.secondaryText)
                    .frame(minWidth: GroupBar.amountWidth, alignment: .trailing)
                if trailingGap > 0 { Color.clear.frame(width: trailingGap - Space.xs, height: 1) }
            }
        }
    }
}

// MARK: leftovers

/// What removed apps left, as a state of the pane on the stage: the total as the figure (under 1 MB said in the
/// sentence, so a few kilobytes do not read as a headline), one row of blocks split by removed app, then one row per
/// removed app, largest first, each opening in place to its parts. Nothing is ticked by default; the empty ticks say so.
struct LeftoversStage: View {
    var model: AppsModel
    var back: () -> Void

    var body: some View {
        let total = model.leftoverBytes
        let words = "left by \(Format.count(model.leftovers.count, "removed app", "removed apps"))"
        let small = total < LeftoversPane.small
        Stage(title: "Apps", figure: small ? nil : StageFigure(text: Format.bytes(total), value: Double(total), qualifier: words),
              sentence: small ? "\(Format.bytes(total)) \(words)" : nil) {
            LeftoversPane(model: model)
        } quiet: {
            QuietButton(title: "Back") { back() }
        } filled: {
            FilledButton(title: model.leftoverTickedShown > 0 ? "Remove \(Format.bytes(model.leftoverTickedShown))" : "Remove",
                         enabled: !model.leftoverTicked.isEmpty) { Task { await model.askToRemoveLeftovers() } }
        }
    }
}

/// Whether a stage's button row (Stage.swift) holds every label whole in a width: each button as wide as its label
/// and its padding (Controls.swift), the gaps between them, and the least room between the quiet and the filled ones.
enum ButtonRowFit {
    static func quietWidth(_ title: String) -> CGFloat {
        label(title, NSFont.systemFont(ofSize: TypeStyle.bodySize)) + 2 * Space.s
    }

    static func filledWidth(_ title: String) -> CGFloat {
        label(title, NSFont.monospacedDigitSystemFont(ofSize: TypeStyle.bodySize, weight: .semibold)) + 2 * Space.m
    }

    /// `quiet` in order, then the trailing `filled` when there is one; a quiet button at the row's end counts as quiet.
    static func fits(quiet: [String], filled: String?, in width: CGFloat) -> Bool {
        let buttons = quiet.map(quietWidth) + (filled.map { [filledWidth($0)] } ?? [])
        // One gap after each button but the last, one more for the spacer, and the spacer's least room.
        return buttons.reduce(0, +) + CGFloat(buttons.count) * Space.xs + Space.m <= width
    }

    /// A label's width as the row draws it, rounded up to the point with one point to spare, so a label that fits
    /// here is never cut there.
    private static func label(_ s: String, _ font: NSFont) -> CGFloat {
        ceil((s as NSString).size(withAttributes: [.font: font]).width) + 1
    }
}

/// The leftovers' picture and list: one calm bar of everything removed apps left, split by app, then one row per
/// removed app.
struct LeftoversPane: View {
    var model: AppsModel

    /// Under this the total is drawn as what it is, nearly nothing: no headline figure, a thin bar.
    static let small: Int64 = 1 << 20

    var body: some View {
        let list = model.leftovers.sorted { $0.allocated > $1.allocated }
        let names = LeftoverName.names(list)
        let total = model.leftoverBytes
        let unseen = model.report?.unseen.isEmpty == false
        // One calm bar (a thin one for nearly nothing); the list keeps the rest of the room and scrolls past that.
        let picture = total < Self.small ? Size.thinBar + 2 * Radius.barInset : BlockRow.height
        VStack(alignment: .leading, spacing: Space.m) {
            BlockRow(items: list.map { l in
                BlockRow.Item(id: l.id, bytes: l.allocated, chosen: model.leftoverTickedBytes(l), mark: .appMissing, name: names[l.id] ?? l.bundleId)
            })
            .frame(height: picture)
            if unseen {
                Text("Containers were not looked at: that needs Full Disk Access.").font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                    .frame(height: Size.textRow, alignment: .leading)
            }
            // One list, so the arrows and Command-A reach every part shown.
            StageScroll(content: Box {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(list) { l in
                        LeftoverRow(model: model, leftover: l, name: names[l.id] ?? l.bundleId, total: total)
                    }
                }
            }
            .tickList(ids: { list.filter(model.leftoverIsOpen).flatMap(\.parts).map(\.id) }, isTicked: { model.leftoverTicked.contains($0) },
                      canTick: { id in list.flatMap(\.parts).first { $0.id == id }?.removable == true },
                      toggle: { id in if let p = list.flatMap(\.parts).first(where: { $0.id == id }) { model.toggleLeftover(p) } }))
        }
    }
}

