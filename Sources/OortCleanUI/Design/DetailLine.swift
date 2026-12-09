// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The detail line (docs/DESIGN.md sections 1 and 9): one row under a picture that says what the block under the
// pointer is. Nothing floats over the picture: the block itself shows the highlight, this row tells about it. At rest
// it is empty: the blocks' own hover and press say they can be pointed at, so no hint explains it. The row keeps its
// height whether a block is pointed at or not, so nothing on the stage moves. The same row serves the
// keyboard's focus on a block and a finger resting on one. Every picture uses it: the Map, Junk's pile, the Apps grid,
// System Data and the views of the person's own files.

import AppKit
import OortCleanCore
import SwiftUI

/// What the detail line says about one block.
public struct DetailInfo: Equatable, Sendable {
    public var id: String
    /// The whole name; the line truncates it in the middle only when the row is too narrow.
    public var name: String
    /// What kind of thing it is, in secondary text.
    public var kind: String
    /// One short sentence when there is something useful to say, else nil.
    public var sentence: String?
    /// The size, in tabular digits at the row's right.
    public var size: String
    /// The block's own colour.
    public var chip: Tone
    /// Hatched like the Map's part no app can see inside.
    public var hatched = false
    /// The app the block is, or belongs to: its own icon takes the chip's place when the icon source has one (the
    /// Apps grid, an app's item in the background; the owner, 2026-12-09). Nil: the chip.
    public var app: AppBundle?

    public init(id: String, name: String, kind: String, sentence: String?, size: String, chip: Tone, hatched: Bool = false,
                app: AppBundle? = nil) {
        // A group named for its kind ("Your files") does not say its kind twice.
        self.id = id; self.name = name; self.kind = kind == name ? "" : kind; self.sentence = sentence?.isEmpty == true ? nil : sentence
        self.size = size; self.chip = chip; self.hatched = hatched; self.app = app
    }

    /// What VoiceOver reads for the block: the same words the line shows.
    public var accessibilityLabel: String { "\(name), \(size)" }
    public var accessibilityHelp: String { ([kind] + (sentence.map { [$0] } ?? [])).filter { !$0.isEmpty }.joined(separator: ". ") }
}

/// The row under a picture. `info` is the block pointed at (or focused, or rested on), nil for none. With none the
/// row shows `rest`: nothing, or a line of its own that the page keeps in that place (the Overview's access line or
/// offer of oort). `rest` stays laid out underneath, so the row's height never changes and its buttons come back
/// as they were.
struct DetailLine<Rest: View>: View {
    var info: DetailInfo?
    @ViewBuilder var rest: Rest
    @State private var shown: DetailInfo?
    @State private var clearing: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.live) private var live
    @Environment(\.stageProbe) private var probe

    var body: some View {
        // Off screen there is no time: the row shows what it is given.
        let s = live ? shown : info
        ZStack(alignment: .leading) {
            rest
                .opacity(s == nil ? 1 : 0)
                .allowsHitTesting(s == nil)
                .accessibilityHidden(s != nil)
            if let s {
                DetailRow(info: s).id(s.id).transition(.opacity)
                    .allowsHitTesting(false)
                    .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, minHeight: DetailLineMetrics.height, maxHeight: DetailLineMetrics.height, alignment: .leading)
        .animation(reduceMotion ? nil : Motion.curve(DetailLineMetrics.crossfade * Motion.slowdown), value: s?.id)
        .probed(probe, .detail)
        .onAppear { shown = info }
        .onChange(of: info) { _, new in
            clearing?.cancel()
            if let new {
                shown = new
            } else {
                clearing = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(Int(DetailLineMetrics.linger * 1000)))
                    if !Task.isCancelled { shown = nil }
                }
            }
        }
        .onDisappear { clearing?.cancel() }
    }
}

extension DetailLine where Rest == DetailHint {
    init(info: DetailInfo?, hint: String?) {
        self.init(info: info) { DetailHint(text: hint) }
    }
}

/// The quiet line when nothing is pointed at. Every picture passes nil today: the row is empty at rest.
struct DetailHint: View {
    var text: String?
    var body: some View {
        if let text {
            Text(text).font(TypeStyle.body).foregroundStyle(Palette.secondaryText).lineLimit(1)
                .allowsHitTesting(false)
        }
    }
}

/// The detail line's measures.
enum DetailLineMetrics {
    static let height: CGFloat = Size.control
    /// Moving between blocks cross-fades the row in this time; with Reduce Motion it swaps at once.
    static let crossfade: Double = 0.1 // off-scale: between the 80 and 120 ms the hover asks for
    /// Crossing the gap between two blocks leaves the pointer on no block for a frame or two: the row keeps the last
    /// block that long, so it does not flash the hint between blocks.
    static let linger: Double = 0.12 // off-scale
    /// The highlight on the block pointed at: an inner outline this wide, in the block's text colour at this strength.
    static let highlightWidth: CGFloat = 1.5 // off-scale: the outline
    static let highlightOpacity: CGFloat = 0.55 // off-scale: the outline's strength against the block
    /// The outline sits this far inside the block's edge, so a band of the block's own colour separates it from
    /// whatever is around the block (a folder's tint on a view's Map is close to the outline's colour).
    static let highlightInset: CGFloat = 2 // off-scale
}

/// One block's row: the colour chip (or the app's own icon), the name, the kind and the sentence, and the size at the right. When the row is
/// too narrow the sentence goes first, then the kind; the name is cut in the middle only when it alone is too long.
private struct DetailRow: View {
    var info: DetailInfo
    @Environment(\.appIcons) private var icons

    var body: some View {
        TextLine(face: .medium, spacing: Space.xs) {
            if let app = info.app, let image = icons.icon(app) {
                DetailAppIcon(image: image).markBeside(.medium)
            } else {
                DetailChip(tone: info.chip, hatched: info.hatched).markBeside(.medium)
            }
            ViewThatFits(in: .horizontal) {
                words(kind: true, sentence: true)
                words(kind: true, sentence: false)
                words(kind: false, sentence: false)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(info.size).font(TypeStyle.amount).foregroundStyle(Palette.text).lineLimit(1).fixedSize()
        }
    }

    @ViewBuilder private func words(kind: Bool, sentence: Bool) -> some View {
        TextLine(face: .medium, spacing: Space.s) {
            Text(info.name).font(TypeStyle.medium).foregroundStyle(Palette.text).lineLimit(1)
                .truncationMode(.middle)
                .fixedSize(horizontal: kind, vertical: false)
            if kind && !info.kind.isEmpty {
                Text(info.kind).font(TypeStyle.body).foregroundStyle(Palette.secondaryText).lineLimit(1).fixedSize()
            }
            if sentence, let s = info.sentence {
                Text(s).font(TypeStyle.body).foregroundStyle(Palette.secondaryText).lineLimit(1).fixedSize()
            }
        }
    }
}

/// The block's colour as a small square with continuous corners, hatched where no app can see inside.
struct DetailChip: View {
    var tone: Tone
    var hatched = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { ctx, size in
            ctx.withCGContext { cg in
                let path = blockPath(CGRect(origin: .zero, size: size), 3)
                cg.addPath(path)
                cg.setFillColor(MapTones.color(scheme == .dark ? tone.dark : tone.light))
                cg.fillPath()
                if hatched {
                    cg.addPath(path); cg.clip()
                    cg.setStrokeColor(MapTones.stripe(dark: scheme == .dark)); cg.setLineWidth(2)
                    var x = -size.height
                    while x < size.width { cg.move(to: CGPoint(x: x, y: size.height)); cg.addLine(to: CGPoint(x: x + size.height, y: 0)); x += 5 }
                    cg.strokePath()
                }
            }
        }
        .frame(width: Size.swatch, height: Size.swatch)
        .accessibilityHidden(true)
    }
}

/// An app's own icon in the chip's place (the owner, 2026-12-09, from mockups: the icon at 16 pt over the icon at
/// 20 pt, a square of its main colour and the apps square). The system icon as it is: no plate or outline is added. A
/// Mac icon's plate sits inset in its square (macOS's grid leaves 12 of 128 on each side); the icon is laid out as wide
/// as its plate, so the plate's left edge is where the chip's is, the words start after the plate by the line's one
/// gap, and they move only by the plate's extra width over the chip's. Its height is the line's (`markBeside`), so the
/// row keeps its height and baseline. Decorative: the name next to it is read.
struct DetailAppIcon: View {
    var image: NSImage

    static let side: CGFloat = 16 // off-scale: the owner's choice, 2026-12-09
    /// The transparent margin on each side of the plate in the icon's square.
    static let plateInset: CGFloat = side * 12 / 128
    /// The plate's width, what the row lays out.
    static var plate: CGFloat { side - 2 * plateInset }

    var body: some View {
        Image(nsImage: image).resizable().interpolation(.high)
            .frame(width: Self.side, height: Self.side)
            .padding(.horizontal, -Self.plateInset)
            .accessibilityHidden(true)
    }
}

/// The highlight on a SwiftUI block under the pointer: an inner outline in the block's own text colour at reduced
/// opacity, with continuous corners, inside the block's edge so its label is never covered. It fades in and out in
/// the detail line's cross-fade time.
struct BlockHighlight: ViewModifier {
    var on: Bool
    var radius: CGFloat
    var ink: Tone
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.overlay {
            // Concentric with the block's corner: the radius less the inset.
            RoundedRectangle(cornerRadius: max(0, radius - DetailLineMetrics.highlightInset), style: .continuous)
                .strokeBorder(ink, lineWidth: DetailLineMetrics.highlightWidth)
                .padding(DetailLineMetrics.highlightInset)
                .opacity(on ? DetailLineMetrics.highlightOpacity : 0)
                .animation(reduceMotion ? nil : Motion.curve(DetailLineMetrics.crossfade * Motion.slowdown), value: on)
                .allowsHitTesting(false)
        }
    }
}

extension View {
    func blockHighlight(_ on: Bool, radius: CGFloat, ink: Tone) -> some View {
        modifier(BlockHighlight(on: on, radius: radius, ink: ink))
    }
}

/// A picture's hovered block, kept in its page's model: set when the pointer comes onto a block (or the keyboard
/// focuses it, or a finger rests on it), cleared when it leaves that block. Leaving one block after entering the next
/// keeps the next.
struct HoverTarget {
    static func update(_ current: inout String?, id: String, inside: Bool) {
        if inside { if current != id { current = id } } else if current == id { current = nil }
    }
}

extension EnvironmentValues {
    /// Off screen only: the block drawn as hovered, by id. Nil in the app, where the pointer decides.
    @Entry public var stillHover: String? = nil
}

/// For the offscreen renders of hover: the detail line alone, and the cross-fade's curve.
@MainActor public enum HoverStills {
    /// The detail line at `width`, showing `info`, or `hint` when it is nil (nil: the empty row at rest).
    public static func line(_ info: DetailInfo?, hint: String?, width: CGFloat) -> AnyView {
        AnyView(DetailLine(info: info, hint: hint).frame(width: width).drawnOffscreen())
    }

    /// How far the cross-fade between two blocks is, `ms` after the pointer crossed: the ease-out curve over
    /// `DetailLineMetrics.crossfade`.
    public static func crossfade(atMs ms: Double) -> Double { Motion.ease(ms / 1000 / DetailLineMetrics.crossfade) }
    public static var crossfadeMs: Double { DetailLineMetrics.crossfade * 1000 }
    /// The pile's first block, by its rule's id.
    public static func firstPileRule(_ m: JunkModel) -> String? { PileItem.items(m).first?.id }
}
