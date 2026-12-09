// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// One thing giving way to another in the same place (docs/DESIGN.md section 4, "A step of a page"): the words of a
// stage's header, a button's name, a picture's caption, the picture itself. The old leaves in half a fade on an
// ease-out; the new comes in on a fade once the old is gone, so the two are never read on top of each other; the whole
// step is 300 ms. Opacity only, so it is the same with Reduce Motion.

import SwiftUI

enum SwapTiming {
    /// How long the old one takes to leave, and how long the new one waits.
    static var half: Double { Motion.fade / 2 }
    /// The old one fading out, for a view that leaves the page (`AnyTransition.swap`).
    static var out: Animation { .easeOut(duration: half) }
    /// The new one fading in once the old one is gone, for a view that comes onto the page.
    static var `in`: Animation { Motion.curve(Motion.fade).delay(half) }
    /// The whole swap, in seconds.
    static var length: Double { half + Motion.fade }

    /// The opacity of the old one and of the new one `t` seconds into a swap. `Swap` draws exactly this, from a
    /// timeline, so the films and the tests see what the app shows.
    static func opacities(at t: Double) -> (old: Double, new: Double) {
        let k = min(1, max(0, t / half))
        return ((1 - k) * (1 - k), Motion.ease((t - half) / Motion.fade))
    }
}

extension AnyTransition {
    /// A view that takes another's place in a page's step: it comes in late and leaves early (`SwapTiming`).
    static var swap: AnyTransition {
        .asymmetric(insertion: .opacity.animation(SwapTiming.in), removal: .opacity.animation(SwapTiming.out))
    }

    /// A picture that takes another's place, as a tab change's pages do: the new one comes in at once on the glide,
    /// so the blocks that leave into it have it to land in; the old one leaves in half a fade.
    static var picture: AnyTransition {
        .asymmetric(insertion: .opacity.animation(Motion.curve(Motion.glide)), removal: .opacity.animation(SwapTiming.out))
    }
}

/// Shows `value`, and when it changes to one of another `key`, the old one fades out and then the new one in, as
/// `SwapTiming` says, drawn from a timeline that runs only while a swap does. The room it takes is the new one's from
/// the moment of the change, and it moves on the glide, so a header whose sentence goes from two lines to one closes up
/// smoothly instead of jumping when the old one goes. A change within the same key (a figure rolling to a new number)
/// is drawn at once, with whatever transition the content has.
struct Swap<Value: Equatable, Content: View>: View {
    var value: Value
    var key: (Value) -> AnyHashable
    @ViewBuilder var content: (Value) -> Content
    @State private var shown: Value?
    @State private var old: Value?
    @State private var startedAt: Date?
    @State private var generation = 0
    @Environment(\.live) private var live

    init(_ value: Value, key: @escaping (Value) -> AnyHashable, @ViewBuilder content: @escaping (Value) -> Content) {
        self.value = value; self.key = key; self.content = content
    }

    var body: some View {
        let now = live ? (shown ?? value) : value
        // Opacity from the clock, not from an animation: a view that comes in the same update its fade starts would
        // lose the fade's delay, and the new words would be read over the old.
        TimelineView(.animation(minimumInterval: nil, paused: !live || old == nil)) { ctx in
            let o = opacities(at: ctx.date)
            // A new key is a new view, so nothing of the old one morphs into it. Both are offered the same room; only
            // the new one's size counts (`SwapStack`), so the old one keeps its own lines and width while it goes.
            SwapStack {
                content(now)
                    .id(key(now))
                    .transition(.identity)
                    .opacity(o.new)
                if live, let old {
                    content(old)
                        .id(key(old))
                        .transition(.identity)
                        .opacity(o.old)
                        .layoutValue(key: SwapOld.self, value: true)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
            // What is shown is held from the first appearance, so the first change, too, starts from it.
            .onAppear { if shown == nil { shown = value } }
            .onChange(of: value) { before, v in take(from: shown ?? before, to: v) }
    }

    private func opacities(at date: Date) -> (old: Double, new: Double) {
        guard live, old != nil, let s = startedAt else { return (0, 1) }
        return SwapTiming.opacities(at: date.timeIntervalSince(s))
    }

    private func take(from s: Value, to v: Value) {
        guard key(s) != key(v) else {
            // The same kind of thing: drawn at once, with the change's own animation (a figure's roll).
            shown = v
            return
        }
        let now = Date()
        var still = Transaction()
        still.disablesAnimations = true
        if old != nil, let began = startedAt {
            let t = now.timeIntervalSince(began)
            if SwapTiming.opacities(at: t).new == 0 {
                // A second change while the old one is still leaving and the first new one not yet shown: the old one
                // goes on leaving and the newest takes the place it leaves.
                withAnimation(Motion.curve(Motion.glide)) { shown = v }
                return
            }
            if t < SwapTiming.length {
                // The first new one is coming in: it leaves from the opacity it has, with no jump.
                let o = SwapTiming.opacities(at: t).new
                start(from: s, to: v, at: now.addingTimeInterval(-(1 - o.squareRoot()) * SwapTiming.half), still)
                return
            }
        }
        start(from: s, to: v, at: now, still)
    }

    private func start(from s: Value, to v: Value, at began: Date, _ still: Transaction) {
        generation += 1
        let g = generation
        withTransaction(still) {
            old = s
            startedAt = began
        }
        // The room follows the new one on the glide; the old one is drawn over it, outside the layout.
        withAnimation(Motion.curve(Motion.glide)) { shown = v }
        let left = max(0, began.addingTimeInterval(SwapTiming.length).timeIntervalSinceNow)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(left))
            guard generation == g else { return }
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { old = nil }
        }
    }
}

/// Marks the view that is leaving, so its size never counts.
private struct SwapOld: LayoutValueKey { static let defaultValue = false }

/// Lays out the view that stays as usual and the one that leaves over it, from the same corner with the same offer: the
/// size is the one that stays alone, nothing when it is nothing.
struct SwapStack: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first { !$0[SwapOld.self] }?.sizeThatFits(proposal) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for s in subviews { s.place(at: bounds.origin, anchor: .topLeading, proposal: proposal) }
    }

    /// The staying view's baselines, so a swapping text sits on its line like a text.
    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews,
                           cache: inout ()) -> CGFloat? {
        guard let first = subviews.first(where: { !$0[SwapOld.self] }) else { return nil }
        let d = first.dimensions(in: proposal)
        return bounds.minY + d[guide]
    }
}

extension Swap where Value == String {
    /// Words that swap whenever they change.
    init(_ text: String, @ViewBuilder content: @escaping (String) -> Content) {
        self.init(text, key: { AnyHashable($0) }, content: content)
    }
}

extension Swap where Value == String? {
    /// Words, or nothing, that swap whenever they change: words that go leave as any old words do.
    init(_ text: String?, @ViewBuilder content: @escaping (String?) -> Content) {
        self.init(text, key: { AnyHashable($0) }, content: content)
    }
}

enum SwapKey {
    /// A figure keeps its key while it stays a number, so its digits roll; a figure that becomes words, or words that
    /// become a figure, swap. The words beside it swap on their own (`qualifier`), so a figure that stays stays.
    static func figure(_ text: String) -> AnyHashable {
        text.contains(where: \.isNumber) ? AnyHashable("#") : AnyHashable(text)
    }

    /// The words beside a figure: "so far" comes and goes with a scan without a swap.
    static func qualifier(_ words: String) -> AnyHashable {
        AnyHashable(words.replacingOccurrences(of: " so far", with: ""))
    }

    /// A button's name rolls its figure ("Clean 12.45 GB" to "Clean 13 GB") and swaps when its words change.
    static func title(_ title: String) -> AnyHashable {
        AnyHashable(String(title.filter { !($0.isNumber || $0 == "." || $0 == ",") }))
    }
}
