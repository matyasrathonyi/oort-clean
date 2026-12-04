// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// A clean is one pane that changes state in place: the exact list before anything moves, then what the clean did
// with the question of SPEC rule 8, then what freeing the space gave back. Nothing is put on top of the page: the
// result of an action is a state of the pane (docs/DESIGN.md, section 5). The Overview keeps its Map in the pane,
// so the Map's own motion carries the moment; Junk shows the same pane without the Map.

import AppKit
import OortCleanCore
import SwiftUI

extension EnvironmentValues {
    /// A fixed moment of a pane's motion, from 0 to 1, for the offscreen renders. Nil in the app, where it animates.
    @Entry var stillProgress: Double?
}

/// What a pane of a clean needs from its model. Junk and Files both run a clean through the same engine, holding
/// folder and question, so they share these views.
@MainActor protocol CleanFlow: AnyObject {
    var step: JunkModel.Step { get }
    var home: String { get }
    var held: [HeldClean] { get }
    func bytes(of plan: CleanPlan) -> Int64
    /// The verb of the clean button: "Clean" in Junk, "Remove" in Files.
    var cleanVerb: String { get }
    /// The one sentence under the figure before anything moves.
    func reviewSentence(_ plan: CleanPlan) -> String
    func cancel()
    func confirmClean() async
    func keep() async
    func putBackFromResult(_ clean: HeldClean) async
    func freeNowAfterClean() async
    func done() async
    /// A clean an agent proposed, shown with its review.
    var proposal: ProposalShown? { get }
}

extension JunkModel: CleanFlow {
    var cleanVerb: String { "Clean" }
    func reviewSentence(_ plan: CleanPlan) -> String {
        "\(Format.count(plan.items.count, "item moves", "items move")) to Recently removed. They can be put back until the space is freed. Nothing else is touched."
    }
}

/// Which state the pane of a clean is in.
enum CleanPaneState: Equatable {
    case none
    case review(CleanPlan)
    case result(JunkModel.Step)

    init(_ step: JunkModel.Step) {
        switch step {
        case .none: self = .none
        case .confirming(let p): self = .review(p)
        default: self = .result(step)
        }
    }

    var isActive: Bool { self != .none }
}

// MARK: before

/// The exact list a clean will follow (SPEC rule 7), as the pane's own state. Cancel at the lower left, the clean
/// at the lower right.
struct CleanReview: View {
    var model: any CleanFlow
    var plan: CleanPlan
    @Environment(\.live) private var live

    var body: some View {
        let bytes = model.bytes(of: plan)
        VStack(alignment: .leading, spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text("\(model.cleanVerb) \(Format.bytes(bytes))").font(Fonts.display(size: CleanResult.figureSize).monospacedDigit())
                    .foregroundStyle(Palette.text)
                Text(model.reviewSentence(plan))
                    .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let p = model.proposal { ProposalHeader(proposal: p) }
            list
            HStack(spacing: Space.xs) {
                QuietButton(title: "Cancel") { model.cancel() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                FilledButton(title: "\(model.cleanVerb) \(Format.bytes(bytes))") { Task { await model.confirmClean() } }
            }
        }
    }

    @ViewBuilder private var list: some View {
        let rows = Box(tone: Palette.box) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(plan.items.enumerated()), id: \.offset) { _, i in
                    ItemRow(title: Format.name(i.path), detail: Format.folder(i.path, home: model.home)) {
                        Swatch(kind: .canGo)
                    } trailing: {
                        Text(Format.bytes(i.privateBytes ?? i.allocated)).font(TypeStyle.amount)
                    }
                }
                ForEach(Array(plan.commands.enumerated()), id: \.offset) { _, c in
                    ItemRow(title: "Runs \(Format.name(c.executable)) \(c.arguments.joined(separator: " "))",
                            detail: "Cannot be put back") { Swatch(kind: .canGo) } trailing: { EmptyView() }
                }
            }
        }
        if live { ScrollView { rows }.frame(maxHeight: 260) } else { rows } // off-scale: the list's tallest
    }
}

// MARK: after

/// What a clean or a freeing did, as the pane's own state: a short title, the one big figure, the free space
/// before and after, one calm line, the list on request at the lower left, and the next step at the lower right.
struct CleanResult: View {
    var model: any CleanFlow
    var step: JunkModel.Step
    /// The volume's size, for the bar of free space.
    var capacity: Int64?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.live) private var live
    @Environment(\.stillProgress) private var still
    @State private var progress = 0.0
    @State private var showList = false
    static let figureSize: CGFloat = 40 // off-scale: the result's one big figure
    static let figureLine: CGFloat = 46 // off-scale: its line height

    // Drawn off screen with no fixed moment, the pane shows its settled state.
    private var p: Double { still ?? (live ? progress : 1) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(spacing: Space.xs) {
                    Text(title).font(TypeStyle.heading).foregroundStyle(Palette.text)
                    if isFreed {
                        // The finishing touch: a check that settles in when the figure has rolled to its value.
                        Image(systemName: "checkmark.circle.fill").font(.system(size: TypeStyle.headingSize))
                            .foregroundStyle(Palette.safe)
                            .opacity(settle)
                            .scaleEffect(0.7 + 0.3 * settle)
                            .accessibilityHidden(true)
                    }
                }
                figure
            }
            if case .freed(let o) = step, let before = o.freeBefore, let after = o.freeAfter, let cap = capacity, cap > 0 {
                FreeBar(before: before, after: after, capacity: cap, progress: rolled)
            }
            Text(line).font(TypeStyle.body).monospacedDigit().foregroundStyle(Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            if !extra.isEmpty {
                Text(extra).font(TypeStyle.body).monospacedDigit().foregroundStyle(problem ? Palette.problem : Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if showList { removedList }
            buttons
        }
        .task(id: stepKey) { await run() }
    }

    private var isFreed: Bool { if case .freed = step { return true }; return false }
    private var stepKey: String {
        switch step {
        case .cleaned: "cleaned"
        case .freed: "freed"
        case .cleaning: "cleaning"
        case .freeing: "freeing"
        default: "other"
        }
    }

    /// The figure's roll, eased out, and the check's settle after it.
    private var rolled: Double { 1 - pow(1 - min(1, p / 0.8), 3) }
    private var settle: Double { min(1, max(0, (p - 0.8) / 0.2)) }

    private func run() async {
        guard still == nil else { return }
        progress = 0
        switch step {
        case .freed, .cleaned: break
        default: return
        }
        if reduceMotion || !live { progress = 1; return }
        // The Map's blocks leave in about 125 ms; the figure rolls with them and settles just after.
        withAnimation(.linear(duration: Motion.roll * 1.25)) { progress = 1 }
        try? await Task.sleep(for: .milliseconds(Int(Motion.roll * 1250)))
        if isFreed {
            // One tap on a trackpad that supports it. Nothing on other devices. No sound.
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        }
    }

    private var title: String {
        switch step {
        case .cleaning: "Moving the items"
        case .cleaned(let o): o.moved.isEmpty ? "Nothing was moved" : "Moved to Recently removed"
        case .freeing: "Freeing the space"
        case .freed: "Space freed"
        case .failed: "Something went wrong"
        default: ""
        }
    }

    @ViewBuilder private var figure: some View {
        let font = Fonts.display(size: Self.figureSize).monospacedDigit()
        switch step {
        case .freed(let o):
            let to = Format.bytes(max(0, o.gained ?? 0))
            RollingText(from: to.map { $0.isNumber ? "0" : $0 }.map(String.init).joined(), to: to, progress: rolled,
                        font: font, lineHeight: Self.figureLine)
                .foregroundStyle(Palette.text)
        case .cleaned(let o):
            let to = Format.bytes(o.movedBytes)
            RollingText(from: to.map { $0.isNumber ? "0" : $0 }.map(String.init).joined(), to: to, progress: rolled,
                        font: font, lineHeight: Self.figureLine)
                .foregroundStyle(Palette.text)
        case .cleaning, .freeing:
            Text(" ").font(font).frame(height: Self.figureLine)
        default:
            EmptyView()
        }
    }

    private var line: String {
        switch step {
        case .cleaning: return "Each item is checked again before it moves."
        case .freeing: return "Deleting the held items for good."
        case .cleaned(let o):
            guard !o.moved.isEmpty else { return "Nothing on the list could be moved." }
            return "\(Format.count(o.moved.count, "item is", "items are")) held and can be put back. Keep them for 7 days, or free the space now?"
        case .freed(let o):
            return "The disk gained \(Format.bytes(o.gained ?? 0)), read from the disk before and after. \(Format.count(o.freedItems, "item was", "items were")) deleted for good."
        case .failed(let why): return why
        default: return ""
        }
    }

    private var problem: Bool {
        switch step {
        case .cleaned(let o): !o.notMoved.isEmpty
        case .freed(let o): !o.failed.isEmpty
        default: false
        }
    }

    private var extra: String {
        switch step {
        case .cleaned(let o):
            var s = o.notMoved.isEmpty ? "" : "\(Format.count(o.notMoved.count, "item was", "items were")) not moved, because they changed or are in use."
            for c in o.commands where c.status != .ran { s += (s.isEmpty ? "" : " ") + "\(Format.name(c.executable)) did not run." }
            return s
        case .freed(let o):
            var s = ""
            if let g = o.gained, differs(g, o.expected) {
                s = "The list said \(Format.bytes(o.expected)). The disk reports its free space with a delay, and shares blocks between files."
            }
            if !o.failed.isEmpty { s += (s.isEmpty ? "" : " ") + "\(Format.count(o.failed.count, "item was", "items were")) not freed and stay held." }
            return s
        default: return ""
        }
    }

    @ViewBuilder private var buttons: some View {
        HStack(spacing: Space.xs) {
            switch step {
            case .cleaned(let o) where !o.moved.isEmpty:
                QuietButton(title: showList ? "Hide the list" : "See what was moved") { showList.toggle() }
                if let f = o.cleanFolder, let held = model.held.first(where: { $0.folder == f }) {
                    QuietButton(title: "Put back") { Task { await model.putBackFromResult(held) } }
                }
                Spacer()
                QuietButton(title: "Free the space now") { Task { await model.freeNowAfterClean() } }
                FilledButton(title: "Keep for 7 days") { Task { await model.keep() } }
            case .freed:
                QuietButton(title: showList ? "Hide the list" : "See what was removed") { showList.toggle() }
                Spacer()
                FilledButton(title: "Done") { Task { await model.done() } }
                    .keyboardShortcut(.defaultAction)
            case .cleaning, .freeing:
                Spacer()
                FilledButton(title: "Done", enabled: false) {}
            default:
                Spacer()
                FilledButton(title: "Done") { Task { await model.done() } }
            }
        }
    }

    @ViewBuilder private var removedList: some View {
        let rows: [(String, String, Int64)] = {
            switch step {
            case .cleaned(let o): return o.moved.map { (Format.name($0.path), Format.folder($0.path, home: model.home), $0.allocated) }
            case .freed(let o): return o.removed.map { (Format.name($0.path), Format.folder($0.path, home: model.home), $0.bytes) }
            default: return []
            }
        }()
        let box = Box(tone: Palette.box) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                    ItemRow(title: r.0, detail: r.1) { EmptyView() } trailing: {
                        Text(Format.bytes(r.2)).font(TypeStyle.amount)
                    }
                }
            }
        }
        if live { ScrollView { box }.frame(maxHeight: 200) } else { box } // off-scale: the list's tallest
    }

    /// More than 1 percent apart, or more than 1 MB.
    private func differs(_ a: Int64, _ b: Int64) -> Bool {
        let d = abs(a - b)
        return d > 1_000_000 && Double(d) > 0.01 * Double(max(a, b))
    }
}

/// The free space before and after, as the volume's bar: what was used, the part this freeing gave back, and free
/// space. The part given back shrinks into free space as the figure rolls. It is drawn at least `minimumMark` wide,
/// so it can be seen on a large disk; the figures under it are the true ones.
struct FreeBar: View {
    var before: Int64
    var after: Int64
    var capacity: Int64
    /// 0 before, 1 after.
    var progress: Double
    static let minimumMark: CGFloat = 8

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            GeometryReader { geo in
                let inner = max(0, geo.size.width - 2 * Radius.barInset)
                let usedAfter = CGFloat(Double(max(0, capacity - after)) / Double(capacity)) * inner
                let gained = CGFloat(Double(max(0, after - before)) / Double(capacity)) * inner
                let mark = max(gained, after > before ? Self.minimumMark : 0) * CGFloat(1 - progress)
                HStack(spacing: 0) {
                    Rectangle().fill(Palette.graphite).frame(width: max(0, usedAfter))
                    Rectangle().fill(Palette.orange).frame(width: mark)
                    Spacer(minLength: 0)
                }
                .frame(width: inner, height: max(0, Size.bar - 2 * Radius.barInset))
                // A pill: the bar's ends are half its height.
                .clipShape(Capsule())
                .padding(Radius.barInset)
            }
            .frame(height: Size.bar)
            .background(Capsule().fill(Palette.track)) // a pill
            .overlay(Capsule().strokeBorder(Palette.quietEdgeBox, lineWidth: 1)) // a pill
            HStack {
                Text("Free before \(Format.bytes(before))").font(TypeStyle.amount).foregroundStyle(Palette.secondaryText)
                Spacer()
                HStack(spacing: Space.xxs) {
                    Text("Free now").font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                    RollingText(from: Format.bytes(before), to: Format.bytes(after), progress: progress,
                                font: TypeStyle.emphasis.monospacedDigit(), lineHeight: Size.textRow - Space.xs)
                        .foregroundStyle(Palette.text)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Digits that roll to a new value, column by column, with tabular widths so nothing beside them moves. Each digit
/// rolls upward from its old value to its new one; characters that are not digits change in place. It always ends
/// on `to`, exactly.
struct RollingText: View, Animatable {
    var from: String
    var to: String
    /// 0 shows `from`, 1 shows `to`.
    var progress: Double
    var font: Font
    var lineHeight: CGFloat

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    /// The share of the roll by which each column to the left starts later.
    static let stagger = 0.08

    var body: some View {
        let t = Array(to), f = Array(from)
        let digits = t.filter(\.isNumber).count
        return HStack(spacing: 0) {
            ForEach(Array(t.enumerated()), id: \.offset) { i, c in
                if let d1 = c.wholeNumberValue, progress < 1 {
                    let fromRight = t.count - 1 - i
                    let j = f.count - 1 - fromRight
                    let d0 = j >= 0 ? (f[j].wholeNumberValue ?? 0) : 0
                    let rank = t[i...].filter(\.isNumber).count - 1
                    DigitColumn(from: d0, to: d1, progress: local(rank, of: digits), font: font, lineHeight: lineHeight)
                } else {
                    Text(String(c)).font(font).frame(height: lineHeight)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(to)
    }

    /// The progress of one column: the rightmost starts first; each eases out.
    private func local(_ rank: Int, of n: Int) -> Double {
        let span = 1 - Self.stagger * Double(max(0, n - 1))
        let p = min(1, max(0, (progress - Self.stagger * Double(rank)) / max(0.01, span)))
        return 1 - pow(1 - p, 3)
    }
}

struct DigitColumn: View {
    var from: Int
    var to: Int
    var progress: Double
    var font: Font
    var lineHeight: CGFloat

    var body: some View {
        let distance = (to - from + 10) % 10
        let v = Double(from) + Double(distance) * progress
        let a = Int(v.rounded(.down)) % 10
        let frac = v - v.rounded(.down)
        return ZStack(alignment: .top) {
            Text("0").font(font).hidden()
            VStack(spacing: 0) {
                Text("\(a)").font(font).frame(height: lineHeight)
                Text("\((a + 1) % 10)").font(font).frame(height: lineHeight)
            }
            .offset(y: -CGFloat(frac) * lineHeight)
        }
        .frame(height: lineHeight, alignment: .top)
        .clipped()
    }
}
