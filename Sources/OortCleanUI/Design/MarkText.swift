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

    /// The face a row's chevron is drawn for: two points under its text, so it reads as a pointer, not a word.
    public var chevron: TextFace { TextFace(size: size - 2) }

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

    var columnAlignment: HorizontalAlignment = .center
    var site: String

    public init(face: TextFace, column: CGFloat? = nil, columnAlignment: HorizontalAlignment = .center,
                file: String = #fileID, line: Int = #line, @ViewBuilder mark: () -> Mark, @ViewBuilder words: () -> Words) {
        self.face = face; self.column = column; self.columnAlignment = columnAlignment; self.mark = mark(); self.words = words()
        site = "\(file):\(line)"
    }

    public var body: some View {
        TextLine(face: face, spacing: face.gap) {
            mark.markBeside(face, column: column, columnAlignment: columnAlignment, file: site, line: 0)
            words
        }
    }
}

extension MarkText where Mark == MarkGlyph {
    /// A mark of the set, in `tone` (nil: the words' own colour), and its words.
    public init(_ icon: OortIcon, face: TextFace, tone: Tone? = nil, column: CGFloat? = nil,
                file: String = #fileID, line: Int = #line, @ViewBuilder words: () -> Words) {
        self.init(face: face, column: column, file: file, line: line, mark: { MarkGlyph(icon: icon, face: face, tone: tone) }, words: words)
    }
}

extension MarkText where Mark == MarkGlyph, Words == Text {
    /// A mark of the set and one text in the face.
    public init(_ icon: OortIcon, _ text: String, face: TextFace, tone: Tone? = nil, column: CGFloat? = nil,
                file: String = #fileID, line: Int = #line) {
        self.init(icon, face: face, tone: tone, column: column, file: file, line: line) { Text(text) }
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

/// A picture that stands for a block of lines (a tile's app icon beside its name and what it is), centred on the
/// block's ink: from the top of the first line's capitals to the last line's baseline. `face` is the first line's.
public struct MarkBlock<Mark: View, Words: View>: View {
    var face: TextFace
    var spacing: CGFloat
    var mark: Mark
    var words: Words

    public init(face: TextFace, spacing: CGFloat? = nil, @ViewBuilder mark: () -> Mark, @ViewBuilder words: () -> Words) {
        self.face = face; self.spacing = spacing ?? face.gap; self.mark = mark(); self.words = words()
    }

    public var body: some View {
        let cap = 2 * face.capMiddle
        HStack(alignment: .textBlockMiddle, spacing: spacing) {
            mark
            words.alignmentGuide(.textBlockMiddle) { d in (d[.firstTextBaseline] - cap + d[.lastTextBaseline]) / 2 }
        }
    }
}

extension VerticalAlignment {
    /// The middle of a block of lines' ink (`MarkBlock`). A view without text: its centre.
    enum TextBlockMiddle: AlignmentID {
        static func defaultValue(in d: ViewDimensions) -> CGFloat { d[VerticalAlignment.center] }
    }
    static let textBlockMiddle = VerticalAlignment(TextBlockMiddle.self)

    /// The middle of the capitals of a text's first line (`capsCentred`). A view without text: its centre.
    enum CapMiddle: AlignmentID {
        static func defaultValue(in d: ViewDimensions) -> CGFloat { d[VerticalAlignment.center] }
    }
    static let capMiddle = VerticalAlignment(CapMiddle.self)
}

extension View {
    /// Centres this text's capitals, not its line box, in a shape `height` high: a button's or a chip's label, a
    /// sidebar row's name. The line box of the system font is taller below the capitals than above them, so centring
    /// the box leaves the capitals a third of a point high at 13 pt and more at larger sizes.
    public func capsCentred(_ face: TextFace, height: CGFloat, horizontal: HorizontalAlignment = .center) -> some View {
        self.alignmentGuide(.capMiddle) { d in d[.firstTextBaseline] - face.capMiddle }
            .frame(height: height, alignment: Alignment(horizontal: horizontal, vertical: .capMiddle))
    }

    /// Places this mark in a `TextLine` (or `MarkText`) of `face`: its centre on the middle of the capitals, laid out
    /// at the text's size in height so it never makes the line taller. A mark of the set centres its own ink in its
    /// frame (`Icon`); any other mark (a tick box, a swatch, an app's icon) fills its frame.
    public func markBeside(_ face: TextFace, column: CGFloat? = nil, columnAlignment: HorizontalAlignment = .center,
                           file: String = #fileID, line: Int = #line) -> some View {
        modifier(MarkBeside(face: face, column: column, columnAlignment: columnAlignment, site: "\(file.split(separator: "/").last ?? ""):\(line)"))
    }
}

struct MarkBeside: ViewModifier {
    var face: TextFace
    var column: CGFloat?
    var columnAlignment: HorizontalAlignment = .center
    var site = ""
    @Environment(\.stageProbe) private var probe

    func body(content: Content) -> some View {
        content
            .modifier(MarkProbe(probe: probe, capMiddle: face.capMiddle, size: face.size, column: column, site: site))
            .frame(width: column, height: face.size, alignment: Alignment(horizontal: columnAlignment, vertical: .center))
            .alignmentGuide(.firstTextBaseline) { d in d[VerticalAlignment.center] + face.capMiddle }
    }
}

/// What the alignment measurement reads (MarkTextTests.swift, `oortclean-shots --align-only`): every mark placed
/// beside text and every line, in window points.
public struct MarkSample: Sendable {
    public var frame: CGRect
    public var capMiddle: CGFloat
    public var textSize: CGFloat
    /// Where the mark was placed: file and line.
    public var site: String
    public init(frame: CGRect, capMiddle: CGFloat, textSize: CGFloat, site: String = "") {
        self.frame = frame; self.capMiddle = capMiddle; self.textSize = textSize; self.site = site
    }
}

private struct MarkProbe: ViewModifier {
    var probe: StageProbe?
    var capMiddle: CGFloat
    var size: CGFloat
    /// The column the mark is placed in: a turned mark's ink can reach past its own frame, never past the column.
    var column: CGFloat?
    var site: String
    @State private var key = UUID()
    func body(content: Content) -> some View {
        if let probe {
            content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { r in
                let w = max(r.width, column ?? 0)
                let f = CGRect(x: r.midX - w / 2, y: r.minY, width: w, height: r.height)
                MainActor.assumeIsolated { probe.recordMark(key, MarkSample(frame: f, capMiddle: capMiddle, textSize: size, site: site)) }
            }
        } else {
            content
        }
    }
}

private struct LineProbe: ViewModifier {
    var probe: StageProbe?
    @State private var key = UUID()
    func body(content: Content) -> some View {
        if let probe {
            content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { r in
                MainActor.assumeIsolated { probe.recordLine(key, r) }
            }
        } else {
            content
        }
    }
}
