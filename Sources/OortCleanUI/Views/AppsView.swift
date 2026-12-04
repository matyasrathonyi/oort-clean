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

    static let workspace = AppIconSource { b in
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.live) private var live

    private var paneState: CleanPaneState { CleanPaneState(model.step) }

    var body: some View {
        Page(title: "Apps") {
            if model.openApp == nil && !model.leftoversOpen && !paneState.isActive && model.phase == .ready {
                QuietButton(title: model.detail ? "Hide details" : "Details") {
                    withAnimation(Motion.reveal(reduceMotion: reduceMotion)) { model.detail.toggle() }
                }
            }
        } content: {
            switch paneState {
            case .review(let plan):
                foldingTile
                CleanReview(model: model, plan: plan)
            case .result(let step):
                foldingTile
                CleanResult(model: model, step: step, capacity: nil)
            case .none:
                if let a = model.openApp {
                    AppPage(model: model, app: a)
                } else if model.leftoversOpen {
                    LeftoversPane(model: model) { withAnimation(Motion.reveal(reduceMotion: reduceMotion)) { model.leftoversOpen = false } }
                } else {
                    grid
                }
            }
        }
        .task { await model.appear() }
        .animation(Motion.reveal(reduceMotion: reduceMotion), value: model.open)
        .animation(Motion.reveal(reduceMotion: reduceMotion), value: paneState.isActive)
        .onChange(of: model.step) { _, s in if s == .none && model.leftovers.isEmpty { model.leftoversOpen = false } }
    }

    // MARK: the grid

    @ViewBuilder private var grid: some View {
        header
        if model.detail { controls }
        switch model.phase {
        case .idle:
            Text("Reading the apps in Applications.").font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
        case .scanning where model.report == nil:
            Text("Reading the apps in Applications.").font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
        case .failed(let why):
            Text("The apps could not be read. \(why)").font(TypeStyle.body).foregroundStyle(Palette.problem)
        default:
            let largest = model.apps.first?.trueSize ?? 1
            AppsGridLayout(spacing: Space.xs) {
                ForEach(model.shown) { a in
                    AppTile(app: a, side: AppTile.side(a.trueSize, largest: largest)) {
                        Task { await model.openPage(a) }
                    }
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.2).combined(with: .opacity))
                }
            }
            .animation(Motion.curve(Motion.glide), value: model.shown.map(\.id))
        }
        if model.detail { details }
    }

    /// The one headline, the same in both levels: what every app takes with what belongs to it.
    private var header: some View {
        HStack(alignment: .center, spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                    Text(Format.bytes(model.total)).font(TypeStyle.figure)
                        .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(model.total)))
                    Text("in \(Format.count(model.apps.count, "app", "apps"))").font(TypeStyle.amount).foregroundStyle(Palette.secondaryText)
                }
                Text(sentence).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
            }
            Spacer(minLength: Space.m)
            if !model.leftovers.isEmpty {
                FilledButton(title: "Review leftovers \(Format.bytes(model.leftoverBytes))") {
                    withAnimation(Motion.reveal(reduceMotion: reduceMotion)) { model.leftoversOpen = true }
                }
            }
        }
    }

    private var sentence: String {
        if model.phase == .scanning && model.report == nil { return "Reading the apps." }
        return model.leftovers.isEmpty ? "Each app is sized with what belongs to it. Press one to see its parts."
            : "Each app is sized with what belongs to it. Removed apps left \(Format.bytes(model.leftoverBytes))."
    }

    // MARK: details

    private var controls: some View {
        HStack(spacing: Space.xs) {
            SearchField(text: Binding(get: { model.search }, set: { model.search = $0 }))
            ForEach(AppsModel.Sort.allCases, id: \.self) { s in
                Chip(title: sortTitle(s), symbol: model.sort == s ? "checkmark" : nil) { model.sort = s }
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
    var action: (() -> Void)?
    @Environment(\.appIcons) private var icons
    @State private var hover = false

    static let minSide: CGFloat = 64   // off-scale: the smallest tile still shows its icon whole
    static let maxSide: CGFloat = 168  // off-scale: the largest app's tile
    static let paneSide: CGFloat = 112 // off-scale: the tile in the pane while it is removed, with its name
    static let radius: CGFloat = 14    // off-scale: the tile's corner, continuous; the icon's own shape sits inside

    static func side(_ size: Int64, largest: Int64) -> CGFloat {
        guard largest > 0 else { return minSide }
        let f = (Double(max(0, size)) / Double(largest)).squareRoot()
        return (minSide + (maxSide - minSide) * f).rounded()
    }

    static let fill = Tone(Category.fill(.apps, step: 0, dark: false), Category.fill(.apps, step: 0, dark: true))
    static let label = Tone(Category.label(on: Category.fill(.apps, step: 0, dark: false)), Category.label(on: Category.fill(.apps, step: 0, dark: true)))

    var body: some View {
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
        .opacity(hover ? 0.9 : 1)
        .animation(Motion.curve(Motion.hover), value: hover)
        .help("\(app.bundle.name), \(Format.bytes(app.trueSize))")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(app.bundle.name), \(Format.bytes(app.trueSize))")
        if let action {
            Button(action: action) { tile.contentShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous)) }
                .buttonStyle(PressStyle()).focusEffectDisabled().onHover { hover = $0 }
        } else {
            tile
        }
    }

    private var iconSide: CGFloat {
        side >= 112 ? side * 0.5 : side >= 84 ? side * 0.52 : side * 0.72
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
    @Environment(\.live) private var live

    var body: some View {
        HStack(spacing: Space.xxs) {
            Image(systemName: "magnifyingglass").foregroundStyle(Palette.secondaryText)
            if live {
                TextField("Search apps", text: $text).textFieldStyle(.plain).font(TypeStyle.body)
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
                }
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                    Text(Format.bytes(app.notRemovable == nil ? model.tickedFrees : app.trueSize)).font(TypeStyle.figure)
                    Text(app.notRemovable == nil ? "frees, of \(Format.bytes(app.trueSize)) with what belongs to it" : "with what belongs to it")
                        .font(TypeStyle.amount).foregroundStyle(Palette.secondaryText)
                }
                if let why = app.notRemovable {
                    Text(why).font(TypeStyle.body).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Ticked: what its identifier or signature ties to it. A folder that only shares its name is shown, never ticked.")
                        .font(TypeStyle.body).foregroundStyle(Palette.secondaryText).fixedSize(horizontal: false, vertical: true)
                }
                if let m = model.message { Text(m).font(TypeStyle.body).foregroundStyle(Palette.secondaryText) }
            }
            Box {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    ForEach(app.parts) { p in
                        PartRow(part: p, ticked: model.ticked.contains(p.id), frees: model.frees(p), home: model.home,
                                reveal: { model.services.reveal($0) }) { model.toggle(p) }
                    }
                }
            }
            HStack(spacing: Space.xs) {
                QuietButton(title: "Back") { model.closePage() }.keyboardShortcut(.cancelAction)
                // oort clean never quits an app: the person quits it, then looks again.
                if app.running { QuietButton(title: "Look again") { Task { await model.scan() } } }
                Spacer()
                FilledButton(title: model.tickedFrees > 0 ? "Remove \(Format.bytes(model.tickedFrees))" : "Remove",
                             enabled: app.notRemovable == nil && !model.ticked.isEmpty) { model.askToRemoveApp() }
                    .keyboardShortcut(.defaultAction)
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

/// One part of an app: its tick, what it is, why it belongs, where it is, and its size.
struct PartRow: View {
    var part: AppPart
    var ticked: Bool
    var frees: Int64
    var home: String
    /// Shows a folder in the Finder, on the person's press: for a folder that only shares the app's name.
    var reveal: ((String) -> Void)? = nil
    var toggle: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Space.xs) {
            CheckBox(state: ticked ? .on : .off, enabled: part.removable, action: toggle)
            VStack(alignment: .leading, spacing: 0) {
                Text(part.evidence == .appBundle ? Format.name(part.path) : part.title).font(TypeStyle.medium).foregroundStyle(Palette.text)
                Text(part.note ?? part.because).font(TypeStyle.body)
                    .foregroundStyle(part.sharedWith.isEmpty && part.evidence != .nameHint ? Palette.secondaryText : Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(Format.path(part.path, home: home)).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: Space.m)
            if part.evidence == .nameHint, let reveal {
                QuietButton(title: "Show in Finder") { reveal(part.path) }
            }
            Text(Format.bytes(ticked ? frees : part.allocated)).font(TypeStyle.amount).foregroundStyle(Palette.text)
        }
        .padding(.vertical, Space.xxs)
    }
}

// MARK: leftovers

/// Support files of apps that are no longer on this Mac, as a state of the pane. Nothing is ticked by default.
struct LeftoversPane: View {
    var model: AppsModel
    var back: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                    Text(Format.bytes(model.leftoverTickedFrees)).font(TypeStyle.figure)
                    Text("chosen of \(Format.bytes(model.leftoverBytes)) left by removed apps").font(TypeStyle.amount).foregroundStyle(Palette.secondaryText)
                }
                Text("Nothing is ticked for you. Each was named by an app that is no longer on this Mac. Tick what you know you do not need.")
                    .font(TypeStyle.body).foregroundStyle(Palette.secondaryText).fixedSize(horizontal: false, vertical: true)
                if model.report?.unseen.isEmpty == false {
                    Text("Containers were not looked at: that needs Full Disk Access.").font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                }
            }
            ForEach(model.leftovers) { l in
                VStack(alignment: .leading, spacing: Space.xs) {
                    SectionHeading(title: l.bundleId) { Text(Format.bytes(l.allocated)).font(TypeStyle.amount).foregroundStyle(Palette.secondaryText) }
                    Text(l.why).font(TypeStyle.body).foregroundStyle(Palette.secondaryText).fixedSize(horizontal: false, vertical: true)
                    Box {
                        VStack(alignment: .leading, spacing: Space.xxs) {
                            ForEach(l.parts) { p in
                                PartRow(part: p, ticked: model.leftoverTicked.contains(p.id), frees: model.frees(p), home: model.home) { model.toggleLeftover(p) }
                            }
                        }
                    }
                }
            }
            HStack {
                QuietButton(title: "Back") { back() }.keyboardShortcut(.cancelAction)
                Spacer()
                FilledButton(title: model.leftoverTickedFrees > 0 ? "Remove \(Format.bytes(model.leftoverTickedFrees))" : "Remove",
                             enabled: !model.leftoverTicked.isEmpty) { Task { await model.askToRemoveLeftovers() } }
            }
        }
    }
}
