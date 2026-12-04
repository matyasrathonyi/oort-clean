// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import AppKit
import SwiftUI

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

/// The moment the space is freed. Not a notice: a card that does not cover the page, whose figure rolls up to what
/// the disk gained, read from the disk, and settles with a check and, on a trackpad, one tap. It never holds the
/// person up: the Done button works from the first frame, and the page under it stays usable.
public struct FreedMoment: View {
    var outcome: FreeOutcome
    /// Fixed progress for the offscreen renders. Nil in the app, where it animates.
    var still: Double?
    var done: () -> Void

    public init(outcome: FreeOutcome, still: Double?, done: @escaping () -> Void) {
        self.outcome = outcome; self.still = still; self.done = done
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.live) private var live
    @State private var progress = 0.0
    @State private var settled = false

    private var p: Double { still ?? progress }
    private var isSettled: Bool { still.map { $0 >= 1 } ?? settled }
    static let figureLine: CGFloat = 34 // off-scale: the title figure's line height

    public var body: some View {
        let gained = max(0, outcome.gained ?? 0)
        let to = Format.bytes(gained)
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .center, spacing: Space.s) {
                ZStack {
                    Circle().fill(Palette.safe)
                    Image(systemName: "checkmark").font(.system(size: TypeStyle.bodySize, weight: .bold))
                        .foregroundStyle(Palette.pressLabel)
                }
                .frame(width: Size.control, height: Size.control)
                .scaleEffect(isSettled || reduceMotion ? 1 : 0.6)
                .opacity(isSettled ? 1 : 0)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Freed").font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                    RollingText(from: to.map { $0.isNumber ? "0" : $0 }.map(String.init).joined(), to: to, progress: p,
                                font: TypeStyle.title.monospacedDigit(), lineHeight: Self.figureLine)
                        .foregroundStyle(Palette.text)
                }
                Spacer(minLength: Space.m)
                FilledButton(title: "Done", action: done)
            }
            Text(sentence(gained)).font(TypeStyle.body).monospacedDigit().foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
            if let after = outcome.freeAfter {
                HStack(spacing: Space.xxs) {
                    Text("Free space").font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                    RollingText(from: Format.bytes(outcome.freeBefore ?? after), to: Format.bytes(after), progress: p,
                                font: TypeStyle.emphasis.monospacedDigit(), lineHeight: Size.textRow - Space.xs)
                }
            }
            if let g = outcome.gained, differs(g, outcome.expected) {
                Text("The list said \(Format.bytes(outcome.expected)). The disk reports its free space with a delay, and shares blocks between files.")
                    .font(TypeStyle.body).monospacedDigit().foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !outcome.failed.isEmpty {
                Text("\(Format.count(outcome.failed.count, "item was", "items were")) not freed and stay held.")
                    .font(TypeStyle.body).foregroundStyle(Palette.problem)
            }
        }
        .padding(Space.l)
        .task {
            guard still == nil else { return }
            if reduceMotion || !live {
                progress = 1
                withAnimation(Motion.curve(Motion.fade)) { settled = true }
                return
            }
            withAnimation(.linear(duration: Motion.roll)) { progress = 1 }
            try? await Task.sleep(for: .milliseconds(Int(Motion.roll * 1000)))
            withAnimation(.spring(duration: Motion.glide, bounce: 0)) { settled = true }
            // One tap on a trackpad that supports it. Nothing on other devices.
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        }
    }

    private func sentence(_ gained: Int64) -> String {
        "The disk gained \(Format.bytes(gained)). \(Format.count(outcome.freedItems, "item was", "items were")) deleted for good."
    }

    /// More than 1 percent apart, or more than 1 MB.
    private func differs(_ a: Int64, _ b: Int64) -> Bool {
        let d = abs(a - b)
        return d > 1_000_000 && Double(d) > 0.01 * Double(max(a, b))
    }
}
