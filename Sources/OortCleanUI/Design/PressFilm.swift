// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Filmstrips of a zero-length press, the press a tap on a touchscreen gives, on a button, a pile block, a sidebar
// row and a Map block. Each frame is the control drawn at a moment of the same press the app draws
// (`PressStill.zeroLength`), captioned with its time and its scale. Drawn off screen by oortclean-shots.

import AppKit
import SwiftUI

@MainActor public enum PressFilm {
    /// The moments drawn, in ms after contact: the press-in (100 ms), the hold to 120 ms, the release to 220 ms.
    public static let times = [0, 17, 33, 50, 100, 120, 150, 170, 220]

    /// A quiet button and the filled button, side by side.
    public static func buttons(dark: Bool) -> CGImage {
        strip(size: CGSize(width: 250, height: 64), dark: dark) {
            HStack(spacing: Space.s) {
                QuietButton(title: "Review") {}
                FilledButton(title: "Clean 12.4 GB") {}
            }
        }
    }

    /// A block of Junk's pile that opens its rule's review.
    public static func pileBlock(dark: Bool) -> CGImage {
        let c = PileContent(title: "Browser caches", glyph: "globe", figure: "4.2 GB", tone: .ticked, opens: "browser")
        return strip(size: CGSize(width: 200, height: 140), dark: dark) {
            PileBlockView(content: c, size: CGSize(width: 168, height: 112), labelAlpha: 1, press: { _ in })
                .frame(width: 168, height: 112)
        }
    }

    /// The sidebar's Junk row.
    public static func sidebarRow(_ model: AppModel, dark: Bool) -> CGImage {
        strip(size: CGSize(width: 216, height: 48), dark: dark) {
            SidebarRow(place: .tab(.junk), model: model) {}
                .frame(width: Size.pane - 2 * Space.xs)
                .background(RoundedRectangle(cornerRadius: Radius.small, style: .continuous).fill(Palette.sidebarSelected)
                    .frame(height: Size.sidebarRow))
        }
    }

    /// A top block of the sample Map, pressed with no zoom after it (a file picked in the Files Map), so the press
    /// itself is what moves.
    public static func mapBlock(dark: Bool) -> CGImage {
        let size = CGSize(width: 400, height: 220)
        let a = MapAnimator()
        let l = MapLayoutEngine.layout(root: MapSamples.mac(), focus: MapAdapter.rootID, bounds: CGRect(origin: .zero, size: size))
        a.apply(l, snap: true)
        a.finish()
        let top = l.blocks.filter { $0.level == 1 }.max { $0.rect.width * $0.rect.height < $1.rect.width * $1.rect.height }?.id ?? 0
        let r = MapRenderer()
        return compose(times.map { ms in
            let s = PressStill.zeroLength(t: Double(ms) / 1000)
            let amount = s.curve.amount(at: s.t)
            let ctx = MapBench.context(size, scale: 2)
            ctx.setFillColor(MapTones.color(dark ? 0x1E1E1E : 0xFFFFFF)); ctx.fill(CGRect(origin: .zero, size: size))
            r.draw(MapPress.apply(a.blocks, pressed: top, amount: amount), in: ctx, state: MapDrawState(dark: dark, scale: 2))
            return (ctx.makeImage(), caption(ms, amount))
        }, frame: size, dark: dark)
    }

    /// The moments of a press followed by what its action starts, in ms after contact: the press-in, the action at
    /// `PressTiming.actionDelay`, then the transition while the press comes back.
    public static let followTimes = [0, 17, 33, 50, 70, 90, 110, 130, 160, 200, 250, 330]

    /// A tap on a nested block of the sample Map (the deepest one with its own label under the point), then the zoom
    /// that makes it the root. Drawn with the app's own animator, press and renderer at 120 Hz.
    public static func mapBlockThenZoom(dark: Bool) -> CGImage {
        let size = CGSize(width: 400, height: 260)
        let tree = MapSamples.mac()
        let l = MapLayoutEngine.layout(root: tree, focus: MapAdapter.rootID, bounds: CGRect(origin: .zero, size: size))
        let labels = Set(MapLabels.images(for: l, dark: dark, scale: 2).keys)
        let a = MapAnimator()
        a.apply(l, snap: true)
        a.finish()
        // The largest labelled block at level 2 with something inside: a folder inside a top block.
        let pick = l.blocks.filter { $0.level == 2 && $0.hasChildren && labels.contains($0.id) }
            .max { $0.rect.width * $0.rect.height < $1.rect.width * $1.rect.height }
            ?? l.blocks.first { $0.level == 1 }!
        let p = CGPoint(x: pick.rect.midX, y: pick.rect.midY)
        let target = MapHit.target(a.blocks, at: p, labelled: { labels.contains($0) })?.block ?? pick
        let press = PressStill.zeroLength(t: 0).curve
        let r = MapRenderer()
        var t = 0.0, zoomed = false
        var frames: [(CGImage?, String)] = []
        for ms in followTimes {
            let until = Double(ms) / 1000
            while t + 1e-9 < until {
                if !zoomed && t + 1e-9 >= PressTiming.actionDelay {
                    let zl = MapLayoutEngine.layout(root: tree, focus: target.id, bounds: CGRect(origin: .zero, size: size),
                                                    previousOrder: l.order)
                    a.apply(zl)
                    zoomed = true
                }
                if zoomed { a.step(1.0 / 120) }
                t += 1.0 / 120
            }
            if !zoomed && until >= PressTiming.actionDelay {
                a.apply(MapLayoutEngine.layout(root: tree, focus: target.id, bounds: CGRect(origin: .zero, size: size), previousOrder: l.order))
                zoomed = true
            }
            let amount = press.amount(at: until)
            let ctx = MapBench.context(size, scale: 2)
            ctx.setFillColor(MapTones.color(dark ? 0x1E1E1E : 0xFFFFFF)); ctx.fill(CGRect(origin: .zero, size: size))
            r.draw(MapPress.apply(a.blocks, pressed: target.id, amount: amount), in: ctx, state: MapDrawState(dark: dark, scale: 2))
            let what = ms < Int(PressTiming.actionDelay * 1000) ? "press-in" : ms == Int(PressTiming.actionDelay * 1000) ? "zoom starts" : "zoom"
            frames.append((ctx.makeImage(), String(format: "%d ms %@, %.1f %%", ms, what, Double(PressCurve.scale(amount)) * 100)))
        }
        return compose(frames, frame: size, dark: dark)
    }

    private static func caption(_ ms: Int, _ amount: Double) -> String {
        String(format: "%d ms, %.1f %%", ms, Double(PressCurve.scale(amount)) * 100)
    }

    private static func strip<V: View>(size: CGSize, dark: Bool, @ViewBuilder _ view: () -> V) -> CGImage {
        let v = view()
        return compose(times.map { ms in
            let s = PressStill.zeroLength(t: Double(ms) / 1000)
            let framed = v
                .frame(width: size.width, height: size.height)
                .background(dark ? Color(white: 0x1E / 255) : .white)
                .environment(\.pressStill, s)
                .environment(\.colorScheme, dark ? .dark : .light)
                .drawnOffscreen()
            let r = ImageRenderer(content: framed)
            r.scale = 2
            r.proposedSize = ProposedViewSize(size)
            return (r.cgImage, caption(ms, s.curve.amount(at: s.t)))
        }, frame: size, dark: dark)
    }

    /// Frames side by side, each with its caption under it.
    public static func compose(_ frames: [(CGImage?, String)], frame: CGSize, dark: Bool) -> CGImage {
        let gap: CGFloat = 12, cap: CGFloat = 26
        let cols = min(frames.count, frame.width > 300 ? 3 : 5)
        let rows = (frames.count + cols - 1) / cols
        let total = CGSize(width: CGFloat(cols) * frame.width + CGFloat(cols - 1) * gap, height: CGFloat(rows) * (frame.height + cap + gap))
        let ctx = MapBench.context(total, scale: 2)
        ctx.setFillColor(MapTones.color(dark ? 0x1E1E1E : 0xFFFFFF)); ctx.fill(CGRect(origin: .zero, size: total))
        for (i, (img, caption)) in frames.enumerated() {
            let x = CGFloat(i % cols) * (frame.width + gap), y = CGFloat(i / cols) * (frame.height + cap + gap)
            if let img {
                ctx.saveGState()
                ctx.translateBy(x: x, y: y + frame.height); ctx.scaleBy(x: 1, y: -1)
                ctx.interpolationQuality = .high
                ctx.draw(img, in: CGRect(origin: .zero, size: frame))
                ctx.restoreGState()
            }
            MapFilm.caption(ctx, caption, at: CGPoint(x: x, y: y + frame.height + 18), dark: dark)
        }
        return ctx.makeImage()!
    }
}
