// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Marks beside text (docs/DESIGN.md section 12). Anything that sits in a row with text (a mark of the set, a state
// coin, a tick box, a swatch, a chevron, an app's icon) is centred on the middle of the capitals of the text's first
// line. These views are the only way to put a mark in a row with words: `MarkText` for a mark and its words,
// `TextLine` for a line that mixes several texts and marks (a size at the end, a chevron), and `.markBeside(_:)` for
// a mark inside a `TextLine`. A call site passes the mark, the words and the text's face; never an offset, a padding or
// an alignment of its own. MarkTextTests.swift and AlignmentRuleTests.swift hold the rule.

import CoreText
import OortCleanMenu
import SwiftUI

/// What a line's words are set in. The mark's place is read from this face's own metrics.
public struct TextFace: Sendable, Equatable {
    public var size: CGFloat
    public var weight: Weight
    /// Funnel Display Bold, the face of titles and big figures.
    public var display: Bool
    /// Tabular digits.
    public var digits: Bool

    public enum Weight: Sendable, Equatable { case regular, medium, semibold }

    public init(size: CGFloat, weight: Weight = .regular, display: Bool = false, digits: Bool = false) {
        self.size = size; self.weight = weight; self.display = display; self.digits = digits
    }

    public static let body = TextFace(size: TypeStyle.bodySize)
    public static let amount = TextFace(size: TypeStyle.bodySize, digits: true)
    public static let medium = TextFace(size: TypeStyle.bodySize, weight: .medium)
    public static let emphasis = TextFace(size: TypeStyle.bodySize, weight: .semibold)
    public static let heading = TextFace(size: TypeStyle.headingSize, weight: .semibold)
    public static let sentence = TextFace(size: TypeStyle.headingSize)
    public static let figure = TextFace(size: TypeStyle.figureSize, display: true, digits: true)
    public static let title = TextFace(size: TypeStyle.titleSize, display: true)

    /// The SwiftUI font.
    public var font: Font {
        if display { return digits ? Fonts.display(size: size).monospacedDigit() : Fonts.display(size: size) }
        let w: Font.Weight = switch weight { case .regular: .regular; case .medium: .medium; case .semibold: .semibold }
        let f = Font.system(size: size, weight: w)
        return digits ? f.monospacedDigit() : f
    }

    /// The Core Text font the metrics are read from: the same face the SwiftUI font draws.
    public var ctFont: CTFont {
        if display, let ct = Fonts.displayCTFont(size: size) { return ct }
        let w: NSFont.Weight = switch weight { case .regular: display ? .bold : .regular; case .medium: .medium; case .semibold: .semibold }
        return NSFont.systemFont(ofSize: size, weight: w) as CTFont
    }

    /// How far above the baseline the middle of the capitals is.
    public var capMiddle: CGFloat { MarkBesideText.capMiddle(ctFont) }
    /// The gap between a mark's ink and these words.
    public var gap: CGFloat { MarkBesideText.gap(size) }
}

/// A mark and its words, the mark first. The mark's ink centre is on the middle of the capitals of the first line;
/// the gap is the face's token; when the words wrap the mark stays with the first line. The mark is laid out at the
/// text's size in height, whatever it draws, so a row with a mark and a row without one have the same height and the
/// same baseline.
public struct MarkText<Mark: View, Words: View>: View {
    var face: TextFace
    /// A column the mark is centred in, for a list whose words line up whatever the mark; nil: the mark's own width.
    var column: CGFloat?
    var mark: Mark
    var words: Words

    public init(face: TextFace, column: CGFloat? = nil, @ViewBuilder mark: () -> Mark, @ViewBuilder words: () -> Words) {
        self.face = face; self.column = column; self.mark = mark(); self.words = words()
    }

    public var body: some View {
        TextLine(face: face, spacing: face.gap) {
            mark.markBeside(face, column: column)
            words
        }
    }
}

extension MarkText where Mark == MarkGlyph {
    /// A mark of the set, in `tone` (nil: the words' own colour), and its words.
    public init(_ icon: OortIcon, face: TextFace, tone: Tone? = nil, column: CGFloat? = nil, @ViewBuilder words: () -> Words) {
        self.init(face: face, column: column, mark: { MarkGlyph(icon: icon, face: face, tone: tone) }, words: words)
    }
}

extension MarkText where Mark == MarkGlyph, Words == Text {
    /// A mark of the set and one text in the face.
    public init(_ icon: OortIcon, _ text: String, face: TextFace, tone: Tone? = nil, column: CGFloat? = nil) {
        self.init(icon, face: face, tone: tone, column: column) { Text(text) }
    }
}

/// A mark of the set at the size its face asks for, in an optional tone.
public struct MarkGlyph: View {
    var icon: OortIcon
    var face: TextFace
    var tone: Tone?

    public var body: some View {
        if let tone { Icon(icon, size: face.size).foregroundStyle(tone) } else { Icon(icon, size: face.size) }
    }
}

/// A line of texts and marks on one baseline: the first text's baseline, which every text of every size shares, and
/// on which every mark inside (`.markBeside(_:)`) is centred by its capitals. The face sets the words' font; a text
/// inside can set another (a figure and its caption).
public struct TextLine<Content: View>: View {
    var face: TextFace
    var spacing: CGFloat?
    var content: Content
    @Environment(\.stageProbe) private var probe

    public init(face: TextFace, spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.face = face; self.spacing = spacing; self.content = content()
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: spacing ?? face.gap) { content }
            .font(face.font)
            .modifier(LineProbe(probe: probe))
    }
}

extension View {
    /// Places this mark in a `TextLine` (or `MarkText`) of `face`: its centre on the middle of the capitals, laid out
    /// at the text's size in height so it never makes the line taller. A mark of the set centres its own ink in its
    /// frame (`Icon`); any other mark (a tick box, a swatch, an app's icon) fills its frame.
    public func markBeside(_ face: TextFace, column: CGFloat? = nil) -> some View {
        modifier(MarkBeside(face: face, column: column))
    }
}

struct MarkBeside: ViewModifier {
    var face: TextFace
    var column: CGFloat?
    @Environment(\.stageProbe) private var probe

    func body(content: Content) -> some View {
        content
            .modifier(MarkProbe(probe: probe, capMiddle: face.capMiddle, size: face.size))
            .frame(width: column, height: face.size)
            .alignmentGuide(.firstTextBaseline) { d in d[VerticalAlignment.center] + face.capMiddle }
    }
}

/// What the alignment measurement reads (MarkTextTests.swift, `oortclean-shots --align-only`): every mark placed
/// beside text and every line, in window points.
public struct MarkSample: Sendable {
    public var frame: CGRect
    public var capMiddle: CGFloat
    public var textSize: CGFloat
    public init(frame: CGRect, capMiddle: CGFloat, textSize: CGFloat) { self.frame = frame; self.capMiddle = capMiddle; self.textSize = textSize }
}

private struct MarkProbe: ViewModifier {
    var probe: StageProbe?
    var capMiddle: CGFloat
    var size: CGFloat
    func body(content: Content) -> some View {
        if let probe {
            content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { r in
                MainActor.assumeIsolated { probe.recordMark(MarkSample(frame: r, capMiddle: capMiddle, textSize: size)) }
            }
        } else {
            content
        }
    }
}

private struct LineProbe: ViewModifier {
    var probe: StageProbe?
    func body(content: Content) -> some View {
        if let probe {
            content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { r in
                MainActor.assumeIsolated { probe.recordLine(r) }
            }
        } else {
            content
        }
    }
}
