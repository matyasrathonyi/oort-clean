// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import OortCleanCore
import SwiftUI

// Junk's stage (docs/DESIGN.md sections 7 and 8): what can go as one figure, one sentence, the pile as the picture,
// "Review" and "Scan again" at the lower left and the Clean button at the lower right. Pressing a block of the pile
// opens that rule's review in place; "Review" opens every item with its tick and its reason, the tools' own cleanups
// and Recently removed, below the pile as a strip. A clean's steps are states of this same stage, around the same pile.
struct JunkView: View {
    @Bindable var model: JunkModel
    /// The volume's size and free space, for the meter of a clean's scene. Nil: no meter.
    var capacity: Int64? = nil
    var free: Int64? = nil
    /// The Map's categories, for the disk's used part.
    var bands: [DiskBand] = []
    /// The age of a read saved by an earlier run, in words ("Scanned 2 hours ago."), said after the sentence.
    var age: String? = nil
    /// The page's Scan before any read: one scan for every tab (`AppModel.scan`). Nil: none offered.
    var scan: (() -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.stillProgress) private var still
    @Environment(\.live) private var live
    @State private var showAll: Set<String> = []
    @State private var openHeld: Set<String> = []
    @State private var progress = 1.0
    @State private var showList = false
    @Environment(\.stillShowList) private var stillShowList
    static let tileBar: CGFloat = 200 // off-scale: a tile's bar at the largest group's size

    var body: some View {
        let phase = JunkScenePhase(model)
        // Only the clean this page started; one started from the Overview shows here only as the figures changing.
        let step = model.step(on: .junk)
        let parts = CleanParts(flow: model, step: step, progress: still ?? progress)
        let active = step != .none
        Stage(title: active ? parts.title : title(phase), figure: active ? parts.figure : figure(phase),
              sentence: active ? parts.sentence : withAge(sentence(phase), phase), note: active ? parts.note : nil,
              noteTone: parts.problem ? Palette.problem : Palette.secondaryText, settle: parts.settle,
              scan: active ? nil : { [model] in ScanReading.junk(model) }) {
            VStack(alignment: .leading, spacing: Space.m) {
                // Only a tool's own cleanup to review: no block moves, so there is no strip to draw. A rule's page and
                // Review show their rules and items once, in the list: no strip of the same rules above it.
                if case .rule(let id) = phase, let g = group(id) {
                    itemsBar(g).transition(.opacity)
                } else if phase != .detail && !(phase == .review && parts.plan?.items.isEmpty == true)
                            // Freed with no disk to draw: the list of what went is the picture, from under the
                            // sentence, with no empty scene above it.
                            && !(phase == .freed && meter(parts) == nil && !parts.rows.isEmpty) {
                    JunkScene(model: model, phase: phase, meter: meter(parts), bands: bands, progress: parts.rolled)
                        .stageBand(phase.stripHeight, least: JunkScenePhase.stripLeast)
                        // The pile gives way to a list, and back, as a tab change's pages do: the new comes in at once
                        // and the old leaves in half a fade, so the stage never goes blank (`AnyTransition.picture`).
                        .transition(.picture)
                }
                // The detail line under the pile, always there while the pile is the picture.
                if !active && phase == .pile { PileDetailLine(model: model) }
                // Before a scan and until the first block of a read, the detail line's room stays, so the box is the size the
                // pile takes and nothing moves when it arrives.
                if !active && (phase == .notScanned || phase == .reading) {
                    Color.clear.frame(height: DetailLineMetrics.height).accessibilityHidden(true)
                }
                below(phase, parts)
            }
        } quiet: {
            // The quiet controls of one step give way to the next step's (`Swap`).
            Group {
                if active { CleanQuiet(parts: parts, showList: $showList) } else { quiet(phase) }
            }
            .transition(.swap)
        } filled: {
            // One filled button through every step: Scan, Clean, then Done. Its name swaps in place, so the button
            // never leaves and comes back (docs/DESIGN.md section 4, "A step of a page").
            let f = filled(phase, parts, active)
            FilledButton(title: f.title, enabled: f.enabled, returnKey: f.returnKey, action: f.action)
        }
        .cleanRoll(step, progress: $progress)
        .onChange(of: step) { showList = false }
        // After a clean, the rows that went leave and the rest close up; the totals roll to the new figures.
        .animation(Motion.curve(Motion.glide), value: model.found)
        .animation(Motion.curve(Motion.glide), value: model.held.map(\.id))
        .animation(Motion.reveal(reduceMotion: reduceMotion), value: phase)
    }

    /// The meter's figures: what the engine read before and after once space was freed; before that, the free space now.
    private func meter(_ parts: CleanParts) -> MeterFigures? {
        if let m = parts.meter(capacity: capacity) { return m }
        guard let c = capacity, let f = free, c > 0 else { return nil }
        return MeterFigures(capacity: c, before: f, after: f)
    }

    private func title(_ phase: JunkScenePhase) -> String {
        if case .rule(let id) = phase, let g = group(id) { return g.title }
        return "Junk"
    }

    private func figure(_ phase: JunkScenePhase) -> StageFigure? {
        switch phase {
        case .notScanned:
            // No figure before a scan, and no made-up one: words, as "Looking…" (the free space is the Overview's).
            return CanGo.notScanned
        case .reading: return StageFigure(text: "Looking…", value: 0)
        case .failed: return nil
        case .rule(let id):
            guard let g = group(id) else { return nil }
            let chosen = model.tickedBytes(g), found = model.foundBytes(g)
            // Everything chosen: the figure says it once.
            return StageFigure(text: Format.bytes(chosen), value: Double(chosen), qualifier: chosen == found ? "chosen" : "chosen of \(Format.bytes(found))")
        case .detail:
            // What is chosen of what was found, or a tool's own cleanup alone as the pile says it (`CanGo`).
            return CanGo.reviewFigure(model)
        case .pile:
            // The one figure of what can go, as the Overview, the Clean button and the sidebar say it (`CanGo`).
            return CanGo.figure(model)
        case .empty where model.onlyToolsTicked:
            // Nothing found, and a tool's own cleanup is due: what Clean runs, counted, never "Zero KB can go".
            return CanGo.toolsOnly(model.tickedToolTitles.count)
        default:
            return StageFigure(text: Format.bytes(model.total), value: Double(model.total), qualifier: "can go")
        }
    }

    private func sentence(_ phase: JunkScenePhase) -> String? {
        // While the rules are read: what is read now, in the place the result's sentence takes after.
        if let line = CanGo.readingLine(model) { return line }
        switch phase {
        case .notScanned: return CanGo.beforeScan
        case .reading: return nil
        case .failed:
            if case .failed(let why) = model.phase { return why }
            return nil
        case .empty: return model.onlyToolsTicked ? Self.toolsLine(model.tickedToolTitles, pile: true) : nil
        case .rule(let id):
            // Why it comes back, then what the person waits for after a clean (`Rule.afterwards`).
            guard let g = group(id) else { return nil }
            return [g.whyItRebuilds, g.afterwards.map { "Afterwards: \($0)" }].compactMap { $0 }.joined(separator: " ")
        case .detail: return summaryLine
        default: return simpleLine
        }
    }

    private func group(_ id: String) -> JunkGroup? { model.report?.groups.first { $0.ruleId == id } }

    /// The page's sentence, then the age of a read saved by an earlier run, on the pile and in Review.
    private func withAge(_ s: String?, _ phase: JunkScenePhase) -> String? {
        guard let age, phase == .pile || phase == .detail || phase == .empty else { return s }
        return s.map { $0 + " " + age } ?? age
    }

    @ViewBuilder private func quiet(_ phase: JunkScenePhase) -> some View {
        switch phase {
        case .rule:
            // Escape and Command-[ go back too: one Back for the window (AppCommands.swift).
            QuietButton(title: "Back") { withAnimation(Motion.reveal(reduceMotion: reduceMotion)) { model.openRule = nil } }
        case .detail:
            QuietButton(title: "Hide") { withAnimation(Motion.reveal(reduceMotion: reduceMotion)) { model.detail = false } }
            scanAgain
        case .pile:
            // While the rules are read the button is there and waits: it opens the list once the read is whole.
            QuietButton(title: "Review", enabled: model.running == nil) {
                withAnimation(Motion.reveal(reduceMotion: reduceMotion)) { model.detail = true }
            }
            scanAgain
        case .empty, .failed:
            scanAgain
            if !model.held.isEmpty {
                QuietButton(title: "Recently removed") { withAnimation(Motion.reveal(reduceMotion: reduceMotion)) { model.detail = true } }
            }
        default:
            EmptyView()
        }
    }

    /// Junk's rules read again, on the pile, in Review and on an empty or failed read. While a read or a clean runs it
    /// waits in its place, so the row never moves (2026-12-08).
    private var scanAgain: some View {
        QuietButton(title: "Scan again", enabled: model.canScanAgain) { Task { await model.scan() } }
    }

    /// The filled button at a step: a clean's (`CleanFilled.spec`), Scan before any read, else Clean. One press: the
    /// clean goes straight to work (the owner, 2026-12-05). "Review" shows every item first. Return presses only a
    /// clean's step, never Clean itself.
    private func filled(_ phase: JunkScenePhase, _ parts: CleanParts, _ active: Bool)
        -> (title: String, enabled: Bool, returnKey: Bool, action: () -> Void) {
        if active {
            let s = CleanFilled.spec(parts)
            return (s.title, s.enabled, true, s.action)
        }
        // Where the Clean button sits once there is something to clean, so the main button never moves.
        if phase == .notScanned, let scan { return ("Scan", true, true, scan) }
        return (CanGo.cleanTitle(model), model.canClean, false, { [model] in Task { await model.clean(from: .junk) } })
    }

    /// What is open below the pile: the exact list, one rule's items, every item, or what a clean moved.
    @ViewBuilder private func below(_ phase: JunkScenePhase, _ parts: CleanParts) -> some View {
        switch phase {
        case .review:
            CleanReviewList(parts: parts).transition(.picture)
        case .rule(let id):
            if let g = group(id) {
                scroll { Box { items(g, why: false) } }
                    .tickList(groups: [g], model: model, showAll: showAll)
                    .transition(.picture)
            }
        case .detail:
            scroll {
                VStack(alignment: .leading, spacing: Space.xl) {
                    let elsewhere = model.historyElsewhere
                    ForEach(model.sections, id: \.name) { s in section(s.name, s.groups, elsewhere: elsewhere).transition(.leaving) }
                    // Safari or Firefox and no Chromium history found: the section holds only their rows.
                    if !elsewhere.isEmpty && !model.sections.contains(where: { $0.name == JunkView.historyGroup }) {
                        section(JunkView.historyGroup, [], elsewhere: elsewhere)
                    }
                    if !model.held.isEmpty || !model.freedAtLaunch.isEmpty || model.keptAtLaunch > 0 { recentlyRemoved }
                }
            }
            .tickList(groups: model.sections.flatMap(\.groups).filter { model.expanded.contains($0.ruleId) }, model: model, showAll: showAll)
            .transition(.picture)
        case .empty where model.detail && (!model.held.isEmpty || model.keptAtLaunch > 0):
            scroll { recentlyRemoved }
        default:
            // Without the volume's figures there is no meter; the list of what went is the picture then.
            if (showList || stillShowList || (phase == .freed && meter(parts) == nil)) && !parts.rows.isEmpty { CleanList(rows: parts.rows).transition(.opacity) }
        }
    }

    private func scroll<C: View>(@ViewBuilder _ c: () -> C) -> some View { StageScroll(content: c()) }

    /// The largest group's size, so each group's bar is to the same scale.
    private var largestGroup: Int64 { model.report?.groups.map(model.foundBytes).max() ?? 0 }

    private var nothingTicked: Bool { model.nothingTicked }

    private var simpleLine: String? {
        if model.found == 0 { return "Nothing the rules name was found." }
        // A pale block an open app keeps says why, in the rule's own words.
        let quit = model.quitToClean
        // The pale blocks say it: what was found stays. No sentence about what goes when nothing does.
        if nothingTicked {
            let words = [model.readyFromReminder ? "Your disk is nearly full." : nil, quit].compactMap { $0 }
            return words.isEmpty ? nil : words.joined(separator: " ")
        }
        // Only a tool's own cleanup is ticked: nothing of the pile goes, which the pale blocks show; the figure is its folder.
        if model.onlyToolsTicked { return [Self.toolsLine(model.tickedToolTitles, pile: true), quit].compactMap { $0 }.joined(separator: " ") }
        // The pile has no ticks: the lit blocks are what goes, the pale ones stay.
        let pale = model.total < model.found ? " The pale blocks stay." : ""
        let split = model.totalSplitLine.map { " " + $0 } ?? ""
        let tail = split + (quit.map { " " + $0 } ?? "")
        // Brought here by the low-disk reminder's "Clean junk": the page says why, and the press is the person's.
        if model.readyFromReminder { return "Your disk is nearly full. Only what rebuilds by itself goes. Press Clean to free it." + tail }
        return "Only what rebuilds by itself goes." + pale + tail
    }

    private var summaryLine: String {
        if model.found == 0 { return "Nothing the rules name was found." }
        // Only a tool's own cleanup is ticked: the boxes show it; the line names it.
        if model.onlyToolsTicked { return Self.toolsLine(model.tickedToolTitles, pile: false) }
        var s = "Only what rebuilds by itself is ticked."
        let tools = model.tickedCommands.count
        if tools > 0 { s += tools == 1 ? " 1 tool also runs its own cleanup." : " \(tools) tools also run their own cleanup." }
        // The review is the one place that says when macOS removes a snapshot.
        if let split = model.totalSplitLine { s += " " + split + " " + JunkModel.snapshotWhen }
        return s
    }

    /// When only tools' own cleanups are ticked, under the headline "1 tool cleanup" (`CanGo.toolsOnly`):
    /// "Unavailable simulators runs its own cleanup. Its own tool decides what goes." on the pile, "Only Unavailable
    /// simulators is ticked. Its own tool decides what goes." in Review. No figure: the tool decides (2026-12-09).
    static func toolsLine(_ titles: [String], pile: Bool) -> String {
        let one = titles.count <= 1, names = Format.list(titles)
        let decides = "\(one ? "Its own tool decides" : "Their own tools decide") what goes."
        if pile { return "\(names) \(one ? "runs its own cleanup" : "run their own cleanups"). " + decides }
        return "Only \(names) \(one ? "is" : "are") ticked. " + decides
    }

    // MARK: groups

    /// The group of the browser history rules (`rules.json`).
    static let historyGroup = "Browser history"

    private func section(_ name: String, _ groups: [JunkGroup], elsewhere: [JunkModel.HistoryElsewhere] = []) -> some View {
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
                    if name == Self.historyGroup && !elsewhere.isEmpty { historyElsewhere(elsewhere, below: !groups.isEmpty) }
                }
            }
        }
    }

    /// Safari, Firefox and Zen: oort clean does not remove their history (Safari's is in a place macOS guards,
    /// Firefox's and Zen's share a file with bookmarks). One sentence, then one row per installed browser whose quiet
    /// button opens it.
    private func historyElsewhere(_ list: [JunkModel.HistoryElsewhere], below: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Clear history in these browsers themselves, from their History menu.")
                .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: Size.textRow, alignment: .leading)
            ForEach(list, id: \.bundleId) { b in
                HStack(spacing: Space.m) {
                    Text(b.name).font(TypeStyle.body).foregroundStyle(Palette.text)
                    Spacer(minLength: Space.m)
                    QuietButton(title: "Open \(b.name)") { model.openBrowser(b) }
                        .fixedSize()
                        .accessibilityHint("Opens \(b.name), where you clear its history.")
                }
                .frame(minHeight: Size.row)
            }
        }
        .padding(.top, below ? Space.xs : 0)
    }

    private func tickState(_ g: JunkGroup) -> CheckBox.State {
        switch model.groupTick(g) {
        case .none: .off
        case .some: .mixed
        case .all: .on
        }
    }

    /// A rule in Review, on one line: its tick, its mark, its name with how many items it found, its bar (the chosen
    /// part in the colour of what goes) and its size, once.
    private func rule(_ g: JunkGroup) -> some View {
        let open = model.expanded.contains(g.ruleId)
        let selectable = g.items.contains(where: model.canTick) || g.command?.blockers.isEmpty == true
        let count = model.needsAccess(g) ? "Needs Full Disk Access to look here"
            : g.command != nil && g.items.isEmpty ? "Runs its own tool" : Format.count(g.items.count, "item", "items")
        return VStack(alignment: .leading, spacing: Space.xxs) {
            TextLine(face: .medium, spacing: Space.xs) {
                CheckBox(state: tickState(g), enabled: selectable, label: g.title,
                         refusal: model.needsAccess(g) ? "Needs Full Disk Access to look here" : "Nothing here can be ticked") {
                    model.toggleGroup(g)
                }
                // The box lines up with the rows' ticks; its target is still a full control.
                .padding(.horizontal, -(Size.control - Size.icon) / 2)
                .markBeside(.medium)
                PlateButton(help: open ? "Hide the items" : "Show the items") {
                    withAnimation(Motion.curve(Motion.fade)) { model.toggleExpanded(g) }
                } label: {
                    TextLine(face: .medium, spacing: Space.xs) {
                        RowMark(glyph: PileItem.glyph(g.ruleId)).markBeside(.medium)
                        TextLine(face: .medium, spacing: Space.xs) {
                            Text(PileItem.shortTitle(g)).font(TypeStyle.medium).foregroundStyle(Palette.text).lineLimit(1)
                                .layoutPriority(1)
                            Text(count).font(TypeStyle.body).foregroundStyle(Palette.secondaryText).monospacedDigit().lineLimit(1)
                        }
                        .help(g.title)
                        Spacer(minLength: Space.m)
                        if model.needsAccess(g) {
                            EmptyView()
                        } else if g.command != nil && g.items.isEmpty {
                            Text(g.command?.folderBytes.map { JunkView.inFolder($0) } ?? "").font(TypeStyle.amount)
                                .foregroundStyle(Palette.secondaryText)
                        } else {
                            GroupBar(found: model.foundBytes(g), chosen: model.tickedBytes(g), largest: largestGroup).markBeside(.body)
                            Text(Format.bytes(model.foundBytes(g))).font(TypeStyle.amount)
                                .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(model.foundBytes(g))))
                                // A fixed column, so every bar starts at the same place and nothing moves when a figure changes width.
                                .frame(minWidth: GroupBar.amountWidth, alignment: .trailing)
                        }
                        MarkGlyph(icon: .chevron, face: TextFace.medium.chevron, tone: Palette.secondaryText)
                            .rotationEffect(.degrees(open ? 90 : 0))
                            .markBeside(.medium, column: Size.check)
                    }
                    .frame(minHeight: Size.row)
                }
                .accessibilityLabel("\(g.title), \(ruleDetail(g, count))")
                .accessibilityValue(open ? "open" : "closed")
            }
            .frame(minHeight: Size.row)
            if open { items(g) }
        }
    }

    /// What VoiceOver reads after a rule's name: how many items, and how much of it is chosen.
    private func ruleDetail(_ g: JunkGroup, _ count: String) -> String {
        let chosen = model.tickedBytes(g)
        if chosen > 0 { return "\(count), \(Format.bytes(chosen)) chosen" }
        return count
    }

    static let itemLimit = 12
    /// A tool's own cleanup has no figure of what goes, only its folder's size: "933.8 MB in its folder".
    static func inFolder(_ b: Int64) -> String { "\(Format.bytes(b)) in its folder" }
    static func toolID(_ g: JunkGroup) -> String { "tool\u{0}" + g.ruleId }

    private func items(_ g: JunkGroup, why: Bool = true) -> some View {
        let limit = Self.itemLimit
        let list = showAll.contains(g.ruleId) ? g.items : Array(g.items.prefix(limit))
        return VStack(alignment: .leading, spacing: 0) {
            if why {
                Text(g.whyItRebuilds).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, g.afterwards == nil ? Space.xs : 0)
                // What the person waits for after a clean (`Rule.afterwards`, docs/RULES.md).
                if let a = g.afterwards {
                    Text("Afterwards: \(a)").font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, Space.xs)
                }
            }
            let sizes = g.items.map(model.upTo), largest = sizes.max() ?? 0, bars = RowShare.shows(sizes)
            // Rows that would read the same (one browser's history in two profiles) say the folder each is in.
            let names = g.items.map { itemName($0).name }
            let same = Set(Dictionary(grouping: names, by: { $0 }).filter { $0.value.count > 1 }.keys)
            ForEach(list, id: \.path) { i in
                let reason = model.reason(i)
                let place = Format.path(i.path, home: model.home)
                let name = itemName(i, same: same)
                // The figure is what the item gives back once macOS removes its snapshots; its line says what comes at once.
                let size = Format.bytes(model.upTo(i))
                TickRow(id: JunkModel.key(i), state: model.isTicked(i) ? .on : .off,
                        refusal: model.canTick(i) ? nil : (reason ?? "This item cannot be ticked"),
                        label: [name.name, reason, place, size].compactMap { $0 }.joined(separator: ", "),
                        path: i.path, reveal: { model.services.reveal(i.path) }, toggle: { model.toggle(i) }) {
                    ItemRow(title: name.name, detail: reason, detailIsSentence: true, place: place,
                            share: bars ? RowShare(bytes: model.upTo(i), chosen: model.isTicked(i) ? model.upTo(i) : 0, largest: largest) : nil) {
                        RowMark(name: name, glyph: PileItem.glyph(g.ruleId))
                    } trailing: {
                        Text(size).font(TypeStyle.amount)
                            .foregroundStyle(model.canTick(i) ? Palette.text : Palette.secondaryText)
                            .frame(minWidth: GroupBar.amountWidth, alignment: .trailing)
                    }
                }
                .transition(.leaving)
            }
            if let c = g.command {
                // The command, then what the tool's own cleanup means: the tool decides what goes, and it cannot be put back.
                let title = "Runs \(Format.name(c.executable)) \(c.arguments.joined(separator: " "))"
                let detail = c.blockers.first.map(JunkModel.text) ?? "It cannot be put back"
                TickRow(id: JunkView.toolID(g), state: model.tickedCommands.contains(g.ruleId) ? .on : .off,
                        refusal: c.blockers.first.map(JunkModel.text),
                        label: "\(title), the tool decides what goes, \(detail)", toggle: { model.toggleGroupCommand(g) }) {
                    ItemRow(title: title, detail: detail, detailIsSentence: true) {
                        RowMark(glyph: .tools)
                    } trailing: {
                        Text(c.folderBytes.map { JunkView.inFolder($0) } ?? "").font(TypeStyle.amount)
                            .foregroundStyle(Palette.secondaryText)
                            .frame(minWidth: GroupBar.amountWidth, alignment: .trailing)
                    }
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
        .environment(\.rowsSpeak, list.contains { model.reason($0) != nil })
        // Under a rule's header the items sit in from its tick; a rule opened from the pile has no header above them.
        .padding(.leading, why ? Space.l : 0)
        .padding(.bottom, why ? Space.xs : 0)
    }

    /// An item's name in a list: its app's name, its project's, or the rule's own name for it ("Default / Cache").
    private func itemName(_ i: JunkItem, same: Set<String> = []) -> ReadableName {
        let r = ReadableName.of(i.path, appURL: model.services.appURL)
        let title = model.title(i)
        // A name made of two folders (a browser profile and its cache) is already readable.
        if title.contains(" / ") { return ReadableName(name: title) }
        // A name another row of the group shares: the folder above it first, "Profile 1 / History".
        guard same.contains(r.name) else { return r }
        return ReadableName(name: Format.name((i.path as NSString).deletingLastPathComponent) + " / " + r.name)
    }

    /// A rule's page: its items as one bar, the chosen part of each in the colour of what goes. The figure above says
    /// the amount once; the rows below name each part.
    private func itemsBar(_ g: JunkGroup) -> some View {
        ShareBar(parts: g.items.map { i in
            ShareBar.Part(id: JunkModel.key(i), bytes: model.upTo(i), chosen: model.isTicked(i) ? model.upTo(i) : 0)
        })
    }

    // MARK: recently removed

    private var recentlyRemoved: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionHeading(title: "Recently removed") {
                // What can be put back, as "Held now" in Settings; a row that could not finish deleting shows its own size.
                let held = model.held.reduce(0) { $0 + $1.bytes }
                if held > 0 { Text(Format.bytes(held)).font(TypeStyle.amount).foregroundStyle(Palette.secondaryText) }
            }
            Box {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    if !model.freedAtLaunch.isEmpty {
                        Text("\(Format.count(model.freedAtLaunch.count, "clean", "cleans")) past 7 days freed at launch.")
                            .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                            .frame(minHeight: Size.textRow)
                    }
                    if model.keptAtLaunch > 0 {
                        Text("\(Format.count(model.keptAtLaunch, "item is", "items are")) on your keep list, so \(model.keptAtLaunch == 1 ? "it stays" : "they stay") held and \(model.keptAtLaunch == 1 ? "was" : "were") not freed. Put \(model.keptAtLaunch == 1 ? "it" : "them") back here.")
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
          if !h.entries.isEmpty {
            HStack(spacing: Space.xs) {
                PlateButton(help: open ? "Hide the items" : "Show the items") {
                    withAnimation(Motion.curve(Motion.fade)) { if open { openHeld.remove(h.id) } else { openHeld.insert(h.id) } }
                } label: {
                    TextLine(face: .medium, spacing: Space.xs) {
                        MarkGlyph(icon: .chevron, face: TextFace.medium.chevron, tone: Palette.secondaryText)
                            .rotationEffect(.degrees(open ? 90 : 0))
                            .markBeside(.medium, column: Size.icon)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(Format.date(h.createdAt)).font(TypeStyle.medium).monospacedDigit()
                            Text("\(Format.count(h.entries.count, "item", "items")), \(Format.bytes(h.bytes)). Kept until \(Format.day(h.keepUntil))")
                                .font(TypeStyle.body).monospacedDigit().foregroundStyle(Palette.secondaryText)
                        }
                        Spacer(minLength: Space.m)
                    }
                    .frame(minHeight: Size.row)
                }
                QuietButton(title: "Put back") { Task { await model.putBack(h) } }
                QuietButton(title: "Free now") { Task { await model.freeNow(h.folder) } }
            }
            .frame(minHeight: Size.row + Space.xs)
            if open {
                ForEach(h.entries) { e in
                    let name = ReadableName.of(e.originalPath, appURL: model.services.appURL)
                    ItemRow(title: name.name, place: Format.path(e.originalPath, home: model.home)) {
                        RowMark(name: name)
                    } trailing: {
                        Text(Format.bytes(e.allocated)).font(TypeStyle.amount)
                        QuietButton(title: "Put back") { Task { await model.putBack(h, only: e) } }
                    }
                }
                .padding(.leading, Space.l)
            }
          }
            ForEach(h.notDeleted) { e in
                NotDeletedRow(entry: e, home: model.home, appURL: model.services.appURL,
                              free: h.freeRow == e.id ? { Task { await model.freeNow(h.folder, onlyNotDeleted: true) } } : nil)
                .frame(minHeight: Size.row)
            }
        }
    }
}

extension View {
    /// The tick rows of these groups, as drawn, are one list: arrows, Shift ranges and Command-A (TickRow.swift).
    @MainActor func tickList(groups: [JunkGroup], model: JunkModel, showAll: Set<String>) -> some View {
        func rows() -> [(String, JunkItem?, JunkGroup)] {
            groups.flatMap { g in
                let shown = showAll.contains(g.ruleId) ? g.items : Array(g.items.prefix(JunkView.itemLimit))
                return shown.map { (JunkModel.key($0), Optional($0), g) } + (g.command != nil ? [(JunkView.toolID(g), nil, g)] : [])
            }
        }
        func find(_ id: String) -> (JunkItem?, JunkGroup)? { rows().first { $0.0 == id }.map { ($0.1, $0.2) } }
        return tickList(ids: { rows().map(\.0) },
                        isTicked: { id in
                            guard let (i, g) = find(id) else { return false }
                            return i.map(model.isTicked) ?? model.tickedCommands.contains(g.ruleId)
                        },
                        canTick: { id in
                            guard let (i, g) = find(id) else { return false }
                            return i.map(model.canTick) ?? (g.command?.blockers.isEmpty == true)
                        },
                        toggle: { id in
                            guard let (i, g) = find(id) else { return }
                            if let i { model.toggle(i) } else { model.toggleGroupCommand(g) }
                        })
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
