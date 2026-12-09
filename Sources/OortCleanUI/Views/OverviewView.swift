// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import OortCleanCore
import SwiftUI

// The Overview's stage (docs/DESIGN.md sections 7 and 8): what can go as the figure (since 2026-12-07, the owner; the
// free space before), the free space as the quiet line under it, the Map as the picture, "Details" at the lower left and
// the Clean button at the lower right. Before any scan the free space is the figure and Scan takes the Clean button's
// place, so the main button never moves. Details keeps the Map
// and opens the legend, the bands, the remainder, the sentence about Storage settings and the Full Disk Access offer
// below it. A clean's steps are states of this stage around the same Map.
struct OverviewView: View {
    var app: AppModel
    @State private var showAll = false
    @State private var progress = 1.0
    @State private var showList = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.stillProgress) private var still
    @Environment(\.live) private var live
    private var model: OverviewModel { app.overview }
    static let detailMapHeight: CGFloat = 260 // off-scale: the Map above the details

    var body: some View {
        // System Data is a state of this stage, never on top of a clean's steps.
        Group {
            if app.systemData.isOpen && !CleanPaneState(app.junk.step(on: .overview)).isActive {
                SystemDataView(app: app)
                    .transition(.opacity)
            } else if app.tuneUp.isOpen && !CleanPaneState(app.junk.step(on: .overview)).isActive {
                TuneUpView(app: app)
                    .transition(.opacity)
            } else {
                overviewStage
                    .transition(.opacity)
            }
        }
        .animation(Motion.reveal(reduceMotion: reduceMotion), value: app.systemData.isOpen)
        .animation(Motion.reveal(reduceMotion: reduceMotion), value: app.tuneUp.isOpen)
    }

    @ViewBuilder private var overviewStage: some View {
        // Only the clean this page started; a clean started in Junk shows here only as the sidebar's figure changing.
        // The removal of the person's own files (a list's Remove, a block's menu) is this page's too.
        let files = app.files
        let junkStep = app.junk.step(on: .overview)
        let ownFiles = junkStep == .none && files.step != .none
        let step = ownFiles ? files.step : junkStep
        let pane = CleanPaneState(step)
        let active = pane.isActive
        let parts = CleanParts(flow: ownFiles ? files : app.junk, step: step, progress: still ?? progress)
        let failed: String? = { if case .failed(let why) = model.phase { return why }; return nil }()
        let lens = active ? nil : files.lens
        // Only a list under the Map (the exact list, the list of what went) takes room from it. A meter keeps its own
        // band and the Map takes the rest, so no height is held for what is not shown (docs/DESIGN.md section 8).
        let listBelow = active && parts.listBelow(showList: showList, capacity: capacityForMeter)
        if !active, files.offer != nil {
            offerStage
        } else {
        Stage(title: active ? parts.title : "Overview",
              figure: active ? parts.figure : lens.map { OverviewLens.figure($0, files) } ?? CanGo.overviewFigure(app),
              sentence: active ? parts.sentence : lens != nil ? OverviewLens.sentence(files)
                  : failed.map { "The disk could not be read. \($0)" } ?? headlineLine,
              note: active ? parts.note : lens != nil ? OverviewLens.note(files) : headlineNote,
              noteTone: parts.problem ? Palette.problem : Palette.secondaryText,
              settle: parts.settle,
              // A view of the Details reads its own files; the indicator is the Overview's scan.
              scan: active || lens != nil ? nil : { [app] in app.overviewScan }) {
            VStack(alignment: .leading, spacing: Space.m) {
                // Details: Everything, Largest, Old and Duplicates. Not on the simple page, and not before a scan.
                let detail = model.detail && model.overview != nil
                let bar = !active && detail
                if bar { LensBar(app: app) }
                // Zoomed in, the trail and its Back always show, also during a clean's steps.
                let shown = app.shownMap
                MapSection(app: app, map: shown, showTrail: shown.trail.count > 1 || (!active && detail && lens == nil))
                    .stageBand(listBelow ? MapSection.mapHeight(pane)
                               : lens != nil ? MapSection.reviewHeight
                               : !active && detail ? Self.detailMapHeight : nil,
                               least: bar ? OverviewLens.mapLeast : MapSection.leastHeight)
                if let lens {
                    // The view's list shares the middle with the Map, as Junk's review does. The row between them
                    // shows only when macOS did not allow one of the person's folders.
                    if OverviewLensDetailLine.shows(app) { OverviewLensDetailLine(app: app) }
                    OverviewLens.list(lens, app: app)
                        .transition(.opacity)
                } else if !active {
                    // The detail line, always there while the Map is: the block under the pointer, or the access
                    // line, the offer of oort or, in Details, the way into Tune up in its place.
                    OverviewDetailLine(app: app, tuneUp: detail)
                }
                if active {
                    below(parts)
                } else if lens == nil, model.detail, case .ready(let o) = model.phase {
                    scroll {
                        VStack(alignment: .leading, spacing: Space.xl) {
                            // Small things macOS can do, each on a press (SPEC section 2, Overview). A quiet chip
                            // first in Details, not another control in the button row, which has no room for it at
                            // the least size: in the row under the Map when that row is free, else here.
                            if !OverviewDetailLine.isFree(app) { TuneUpEntryRow(app: app) }
                            MapDetails(app: app)
                            // What a removal of the person's own files holds, right under the Map's legend, as Apps
                            // shows its own under its picture.
                            if !files.held.isEmpty { OwnFilesHeld(model: files) }
                            volumeBox(o)
                            ForEach(o.bands, id: \.kind) { b in bandSection(b, o) }
                        }
                    }
                    .task { await files.loadHeld() }
                    .transition(.opacity)
                }
            }
        } quiet: {
            if active {
                CleanQuiet(parts: parts, showList: $showList)
            } else if let lens {
                OverviewLens.quiet(lens, app: app)
            } else if model.overview != nil {
                QuietButton(title: model.detail ? "Hide details" : "Details") {
                    withAnimation(Motion.reveal(reduceMotion: reduceMotion)) {
                        if model.detail { app.closeLens() }
                        model.detail.toggle()
                    }
                }
                // The whole disk afresh, with Junk and Apps: one scan, as one press. On every result, Details open or
                // not; while a scan or a clean runs it waits in its place, so the row never moves (2026-12-08).
                QuietButton(title: "Scan again", enabled: app.canScanAgainOverview) { Task { await app.scanAgain() } }
                if model.detail {
                    if model.overview?.systemData != nil {
                        QuietButton(title: "What is in System Data") {
                            withAnimation(Motion.reveal(reduceMotion: reduceMotion)) { app.systemData.open() }
                        }
                    }

                }
            }
        } filled: {
            if active {
                CleanFilled(parts: parts)
            } else if let lens {
                OverviewLens.filled(lens, files)
            } else if !CanGo.hasResult(app.junk) && app.junk.phase != .scanning {
                // Before a scan: Scan, where Clean sits once there is a result, so the main button never moves. Nothing
                // is read until it is pressed (the owner, 2026-12-07).
                FilledButton(title: "Scan", enabled: !app.isScanning) { Task { await app.scan() } }
            } else {
                // One press cleans what Junk ticked, the orange blocks of the Map (the owner, 2026-12-05). On an earlier
                // run's result it reads the rules again first (`JunkModel.clean`).
                FilledButton(title: CanGo.cleanTitle(app.junk), enabled: app.junk.canClean, returnKey: false) {
                    Task { await app.junk.clean(from: .overview) }
                }
            }
        }
        .cleanRoll(step, progress: $progress)
        .onChange(of: step) { showList = false }
        .animation(Motion.reveal(reduceMotion: reduceMotion), value: pane.isActive)
        .animation(Motion.curve(Motion.glide), value: files.lens)
        .animation(Motion.curve(Motion.glide), value: files.selection.isEmpty)
        }
    }

    /// The offer of oort as a state of this stage (SPEC section 7; the owner chose this design, "B, three marks", on
    /// 2026-12-07): the title "Keep in oort", one figure, the Map lighting exactly the files of that amount, three
    /// marks under it and one button. Back at the lower left; both in the stage's anchored row.
    private var offerStage: some View {
        let files = app.files
        return Stage(title: "Keep in oort", figure: OfferPane.figure(files.offer ?? 0, files), sentence: nil, note: nil,
                     noteTone: Palette.secondaryText, settle: nil) {
            VStack(alignment: .leading, spacing: Space.m) {
                // The offer from the Overview's line: the disk with the person's own files lit; from a list, the
                // view's Map with the files of its amount lit.
                MapCanvas(model: files.offerMap ?? (files.showsMap ? files.map : app.map))
                OfferPane.marks
            }
        } quiet: {
            OfferPane.quiet(files)
        } filled: {
            OfferPane.filled(files)
        }
        .transition(.opacity)
    }

    /// Below the Map in a clean: the exact list, the meter once space was freed, and the list on request.
    @ViewBuilder private func below(_ parts: CleanParts) -> some View {
        if parts.plan != nil {
            CleanReviewList(parts: parts)
        } else {
            if let m = parts.meter(capacity: model.overview?.volume.totalCapacity) {
                DiskPicture(capacity: m.capacity, before: m.before, given: max(0, m.after - m.before), bands: DiskBand.meter(app, parts),
                            progress: parts.rolled, after: m.after,
                            fromHeld: !parts.flow.freesAtOnce)
                    .stageBand(DiskPicture.compactHeight, least: DiskPicture.leastHeight)
            }
            // Without the volume's figures there is no meter; the list of what went is the picture then.
                if (showList || (parts.isFreed && parts.meter(capacity: capacityForMeter) == nil)) && !parts.rows.isEmpty { CleanList(rows: parts.rows) }
        }
    }

    private func scroll<C: View>(@ViewBuilder _ c: () -> C) -> some View { StageScroll(content: c()) }

    private var capacityForMeter: Int64? { model.overview?.volume.totalCapacity }

    /// The quiet line under the figure: the free space, the one true number before a scan too, and the age of a
    /// result from an earlier run. When the figure is the free space it is not said twice.
    private var headlineLine: String? {
        let j = app.junk
        let age = CanGo.overviewAge(app)
        if case .failed = j.phase {
            return ["The rules could not run, so nothing is marked to go.", age].compactMap { $0 }.joined(separator: " ")
        }
        // While the rules are read: what is read now, as Junk says it.
        if let line = CanGo.readingLine(j) { return line }
        // The first read of Junk: the words the Overview has always said while it looks.
        if j.phase == .scanning && !CanGo.hasResult(j) { return "Finding what can go." }
        let free = CanGo.hasResult(j) ? CanGo.freeLine(app) : nil
        let words = [free, age].compactMap { $0 }
        // Before any scan: the promise, which also holds the line the free space takes later, so nothing moves.
        if words.isEmpty && !app.scanAsked { return CanGo.beforeScan }
        return words.isEmpty ? nil : words.joined(separator: " ")
    }

    /// A second quiet line, only when there is more to say about the figure: what comes back only once macOS removes
    /// its snapshots, or what a clean holds while nothing is ticked.
    private var headlineNote: String? {
        let j = app.junk
        guard CanGo.hasResult(j) else { return nil }
        if j.nothingTicked {
            // What a clean holds is a small pale block of the Map, often too small to carry its name: the line names it.
            let held = app.map.tree?.bytes(of: .held) ?? 0
            return held > 0 ? "\(Format.bytes(held)) is held for undo." : nil
        }
        return j.totalSplitLine
    }

    private func tone(_ k: OverviewModel.BarPart.Kind) -> Tone? {
        switch k {
        case .named: Palette.blue
        case .remainder: Palette.graphite
        case .otherVolumes: Palette.lightGraphite
        case .free: nil
        }
    }

    private func volumeBox(_ o: Overview) -> some View {
        // The headline's free space and the disk's whole size, so the page says one "used" and one "free" (`CanGo.disk`).
        let d = CanGo.disk(app) ?? (o.used, o.volume.totalCapacity, model.barParts)
        let parts = d.parts
        return VStack(alignment: .leading, spacing: Space.s) {
            // The Overview's headings share the Map's edge, where "Whole disk" stands (one left edge on a page).
            SectionHeading(title: "This Mac's disk", inset: 0)
            Box {
                VStack(alignment: .leading, spacing: Space.s) {
                    HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                        Text("\(Format.bytes(d.used)) used").font(TypeStyle.figure)
                        Text("of \(Format.bytes(d.capacity))").font(TypeStyle.amount)
                            .foregroundStyle(Palette.secondaryText)
                    }
                    PillBar(parts: parts.compactMap { p in tone(p.kind).map { BarSegment(id: p.id, tone: $0, bytes: p.bytes) } },
                            total: d.capacity)
                    VStack(spacing: Space.xxs) {
                        ForEach(parts) { p in LegendRow(tone: tone(p.kind), title: p.title, amount: Format.bytes(p.bytes)) }
                    }
                    Text(o.remainderLabel).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(o.storageSettingsNote).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func bandSection(_ b: OverviewBand, _ o: Overview) -> some View {
        let unreadable: String
        switch b.kind {
        case .namedWithFullDiskAccess: unreadable = "Needs Full Disk Access"
        case .namedWithAdministrator: unreadable = "Needs an administrator"
        default: unreadable = "Not visible"
        }
        let limit = 8
        let parts = b.kind == .namedWithoutPermission && !showAll ? Array(b.parts.prefix(limit)) : b.parts
        return VStack(alignment: .leading, spacing: Space.s) {
            SectionHeading(title: b.title, inset: 0) {
                Text(b.bytes.map(Format.bytes) ?? "In the remainder").font(TypeStyle.amount)
                    .foregroundStyle(b.bytes == nil ? Palette.secondaryText : Palette.text)
            }
            Box {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    if b.kind != .namedWithoutPermission {
                        Text(bandNote(b)).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.bottom, Space.xxs)
                    }
                    ForEach(Array(parts.enumerated()), id: \.offset) { _, p in
                        let readable = p.bytes != nil && !(b.kind != .namedWithoutPermission && p.partlyRefused)
                        ItemRow(title: Format.path(p.path, home: model.home),
                                detail: b.kind == .namedWithoutPermission ? p.dealtWith : nil) {
                            RowMark(glyph: .folder, tone: Palette.graphite)
                        } trailing: {
                            Text(readable ? Format.bytes(p.bytes ?? 0) + (p.partlyRefused ? " or more" : "") : unreadable)
                                .font(TypeStyle.amount)
                                .foregroundStyle(readable ? Palette.text : Palette.secondaryText)
                        }
                    }
                    if b.kind == .namedWithoutPermission && b.parts.count > limit {
                        HStack {
                            QuietButton(title: showAll ? "Show fewer" : "Show all \(b.parts.count)") { showAll.toggle() }
                            Spacer()
                        }
                        .padding(.top, Space.xxs)
                    }
                    if b.kind == .namedWithFullDiskAccess && model.fullDiskAccessWouldHelp {
                        HStack {
                            QuietButton(title: "Open Full Disk Access settings") { model.openFullDiskAccessSettings() }
                            Spacer()
                        }
                        .padding(.top, Space.xxs)
                    }
                    if b.kind == .notVisibleToAnyApp {
                        Text(snapshotLine(o.snapshots)).font(TypeStyle.body).foregroundStyle(Palette.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func snapshotLine(_ s: SnapshotList) -> String {
        guard s.readable else { return "Local snapshots cannot be listed." }
        if s.names.isEmpty { return "No local snapshots." }
        return "\(Format.count(s.names.count, "local snapshot", "local snapshots")). \(s.note)"
    }

    private func bandNote(_ b: OverviewBand) -> String {
        switch b.kind {
        case .namedWithFullDiskAccess:
            return "Without Full Disk Access these sizes cannot be read, so they are inside the remainder. Leftovers of removed apps can then be reviewed in Apps."
        case .namedWithAdministrator:
            return "Only an administrator can read these, so they are inside the remainder. macOS manages them. oort clean does not remove them."
        default:
            return b.note
        }
    }
}
