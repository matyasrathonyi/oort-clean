// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// One thing giving way to another in the same place (docs/DESIGN.md section 4, "A step of a page"): the words of a
// stage's header, a button's name, a picture's caption, the picture itself. The old leaves in half a glide on the
// ease-out curve; the new comes in on the glide, a quarter of a glide later, so the two are never read on top of each
// other; the whole step is 300 ms. The same rule as a tab change, whose old stage leaves in half the time. Opacity
// only, so it is the same with Reduce Motion.

import SwiftUI

enum SwapTiming {
    /// The old one fading out.
    static var out: Animation { .easeOut(duration: Motion.glide / 2) }
    /// The new one fading in, after the old one is mostly gone.
    static var `in`: Animation { Motion.curve(Motion.glide).delay(Motion.glide / 4) }
    /// The whole swap, in seconds.
    static var length: Double { Motion.glide / 4 + Motion.glide }

    /// The opacity of the old one and of the new one `t` seconds into a swap, as `SwapTiming` plays them. For the
    /// offscreen films and the tests.
    static func opacities(at t: Double) -> (old: Double, new: Double) {
        let half = Motion.glide / 2
        let k = min(1, max(0, t / half))
        let old = (1 - k) * (1 - k) // ease-out of the fade: 1 - (1 - (1 - k)^2)
        let n = Motion.ease((t - Motion.glide / 4) / Motion.glide)
        return (old, t <= Motion.glide / 4 ? 0 : n)
    }
}

extension AnyTransition {
    /// A view that takes another's place in a page's step: it comes in late and leaves early (`SwapTiming`).
    static var swap: AnyTransition {
        .asymmetric(insertion: .opacity.animation(SwapTiming.in), removal: .opacity.animation(SwapTiming.out))
    }

    /// A picture that takes another's place, as a tab change's pages do: the new one comes in at once on the glide,
    /// so the blocks that leave into it have it to land in; the old one leaves in half a glide.
    static var picture: AnyTransition {
        .asymmetric(insertion: .opacity.animation(Motion.curve(Motion.glide)), removal: .opacity.animation(SwapTiming.out))
    }
}

/// Shows `value`, and when it changes to one of another `key`, the old one fades out over the new one as `SwapTiming`
/// says. The room it takes is the new one's from the moment of the change, and it moves on the glide, so a header
/// whose sentence goes from two lines to one closes up smoothly instead of jumping when the old one goes. A change
/// within the same key (a figure rolling to a new number) is drawn at once, with whatever transition the content has.
struct Swap<Value: Equatable, Content: View>: View {
    var value: Value
    var key: (Value) -> AnyHashable
    @ViewBuilder var content: (Value) -> Content
    @State private var shown: Value?
    @State private var old: Value?
    @State private var oldGone = true
    @State private var newIn = true
    @State private var generation = 0
    @Environment(\.live) private var live

    init(_ value: Value, key: @escaping (Value) -> AnyHashable, @ViewBuilder content: @escaping (Value) -> Content) {
        self.value = value; self.key = key; self.content = content
    }

    var body: some View {
        let now = live ? (shown ?? value) : value
        // A new key is a new view, so nothing of the old one morphs into it; it comes in with no transition of its own.
        // Both are offered the same room; only the new one's size counts (`SwapStack`), so the old one keeps its own
        // lines and width while it goes.
        SwapStack {
            content(now)
                .id(key(now))
                .transition(.identity)
                .opacity(live && !newIn ? 0 : 1)
            if live, let old {
                content(old)
                    .id(key(old))
                    .transition(.identity)
                    .opacity(oldGone ? 0 : 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
            // What is shown is held from the first appearance, so the first change, too, starts from it.
            .onAppear { if shown == nil { shown = value } }
            .onChange(of: value) { before, v in take(from: shown ?? before, to: v) }
    }

    private func take(from s: Value, to v: Value) {
        guard key(s) != key(v) else {
            // The same kind of thing: drawn at once, with the change's own animation (a figure's roll).
            shown = v
            return
        }
        generation += 1
        let g = generation
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            old = s
            oldGone = false
            newIn = false
        }
        // The room follows the new one on the glide; the old one is drawn over it, outside the layout.
        withAnimation(Motion.curve(Motion.glide)) { shown = v }
        withAnimation(SwapTiming.out) { oldGone = true }
        withAnimation(SwapTiming.in) { newIn = true } completion: {
            if generation == g { old = nil }
        }
    }
}

/// Lays its first view out as usual and the others over it, from the same corner with the same offer: the size is
/// the first one's alone.
struct SwapStack: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(proposal) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for s in subviews { s.place(at: bounds.origin, anchor: .topLeading, proposal: proposal) }
    }

    /// The first view's baselines, so a swapping text sits on its line like a text.
    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews,
                           cache: inout ()) -> CGFloat? {
        guard let first = subviews.first else { return nil }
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

enum SwapKey {
    /// A figure keeps its key while it stays a number with the same words beside it, so its digits roll; a figure
    /// that becomes words, or words that become a figure, swap. "so far" comes and goes with a scan without a swap.
    static func figure(_ text: String, qualifier: String) -> AnyHashable {
        let words = qualifier.replacingOccurrences(of: " so far", with: "")
        return text.contains(where: \.isNumber) ? AnyHashable("#" + words) : AnyHashable(text + "\u{0}" + words)
    }

    /// A button's name rolls its figure ("Clean 12.45 GB" to "Clean 13 GB") and swaps when its words change.
    static func title(_ title: String) -> AnyHashable {
        AnyHashable(String(title.filter { !($0.isNumber || $0 == "." || $0 == ",") }))
    }
}
