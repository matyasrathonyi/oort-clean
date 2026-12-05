// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Tune up, as a state of the Overview's pane (no tab of its own, no card over the picture): a short list in three
// boxes, what runs as you, what asks for an administrator's password, and what opens macOS's own place. Each task is
// its title, one true sentence and one quiet button. After a run, the row says how it ended, in the row. No filled
// button: nothing here is the page's one action.

import OortCleanCore
import SwiftUI

struct TuneUpView: View {
    var app: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var model: TuneUpModel { app.tuneUp }

    var body: some View {
        Stage(title: "Tune up", figure: nil,
              sentence: "Small things macOS can do. Nothing is read or run until you press its button.",
              note: runningNote) {
            if let list = model.list {
                StageScroll(content: VStack(alignment: .leading, spacing: Space.l) {
                    section("Runs as you", list.entries(.plain))
                    section("Asks for an administrator's password", list.entries(.administrator))
                    section("Opens macOS's own place", list.entries(.guide))
                })
            } else {
                StageCalm(symbol: "exclamationmark.triangle", line: "The list of tasks could not be read, so nothing runs here.")
            }
        } quiet: {
            QuietButton(title: "Back") { withAnimation(Motion.reveal(reduceMotion: reduceMotion)) { model.close() } }
        } filled: {
            EmptyView()
        }
    }

    private var runningNote: String? {
        guard let t = model.running, let e = model.list?.tasks.first(where: { $0.id == t }) else { return nil }
        return "\(e.title) is running. You can leave this page; it goes on."
    }

    @ViewBuilder private func section(_ title: String, _ entries: [TuneUpEntry]) -> some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: Space.s) {
                SectionHeading(title: title)
                Box {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { i, e in
                            if i > 0 { Divider().overlay(Palette.quietEdgeBox) }
                            TuneUpRow(model: model, entry: e)
                        }
                    }
                }
            }
        }
    }
}

/// One task: its title, its sentence, how its last run ended, and its button.
struct TuneUpRow: View {
    var model: TuneUpModel
    var entry: TuneUpEntry

    var body: some View {
        let state = model.state(entry.id)
        HStack(alignment: .center, spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(entry.title).font(TypeStyle.medium).foregroundStyle(Palette.text)
                Text(entry.sentence).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if let line = Self.line(state) {
                    Label(line.text, systemImage: line.symbol)
                        .font(TypeStyle.body).foregroundStyle(line.tone)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: Space.m)
            if state == .running {
                Text("Running\u{2026}").font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                    .frame(height: Size.control)
            } else {
                QuietButton(title: entry.button, enabled: model.canPress(entry.id)) {
                    Task { await model.press(entry.id) }
                }
                .fixedSize()
                .accessibilityLabel(entry.button.replacingOccurrences(of: "\u{2026}", with: "") + ", " + entry.title)
            }
        }
        .padding(.vertical, Space.s)
        .animation(Motion.curve(Motion.fade), value: state)
    }

    /// The row's state line: how the last run ended, as a state of the row, not an alert.
    static func line(_ s: TuneUpModel.RowState) -> (text: String, symbol: String, tone: Tone)? {
        switch s {
        case .rest, .running: nil
        case .done(let t): (t, "checkmark.circle.fill", Palette.safe)
        case .failed(let t): (t, "exclamationmark.circle.fill", Palette.problem)
        }
    }
}

/// The way into Tune up from the Overview's Details: one row, the whole row the target.
struct TuneUpEntryRow: View {
    var app: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Box {
            PlateButton(action: { withAnimation(Motion.reveal(reduceMotion: reduceMotion)) { app.tuneUp.open() } }) {
                HStack(spacing: Space.s) {
                    Image(systemName: "wrench.and.screwdriver").font(.system(size: TypeStyle.bodySize, weight: .medium))
                        .foregroundStyle(Palette.graphite).frame(width: Size.icon, height: Size.icon)
                    Text("Tune up").font(TypeStyle.medium).foregroundStyle(Palette.text).fixedSize()
                    Text("Restart the Finder, flush the DNS cache, verify the disk and more, each only on your press.")
                        .font(TypeStyle.body).foregroundStyle(Palette.secondaryText).lineLimit(1).truncationMode(.tail)
                        .help("Restart the Finder, flush the DNS cache, verify the disk and more, each only on your press.")
                    Spacer(minLength: Space.m)
                    Image(systemName: "chevron.right").font(.system(size: TypeStyle.bodySize - 2, weight: .semibold))
                        .foregroundStyle(Palette.secondaryText)
                }
                .frame(height: Size.row)
            }
            .accessibilityLabel("Tune up")
            .accessibilityHint("Opens small things macOS can do. Nothing runs until you press a task's button.")
        }
    }
}
