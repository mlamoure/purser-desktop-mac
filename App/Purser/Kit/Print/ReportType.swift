import AppKit
import CoreText

/// The sizes and faces of a printed report, and how words are measured, broken and drawn. All of it
/// is Core Text, which may be used on any thread.
struct ReportType: Sendable {
    enum Face: Hashable, Sendable { case title, section, figure, body, strong, small, column }

    private struct Font: @unchecked Sendable {
        // A font never changes.
        let font: CTFont
        let ascent: CGFloat
        let height: CGFloat

        init(_ font: NSFont) {
            self.font = font as CTFont
            ascent = CTFontGetAscent(self.font)
            height =
                (ascent + CTFontGetDescent(self.font) + CTFontGetLeading(self.font) + 1).rounded(
                    .up)
        }
    }

    private let fonts: [Face: Font]

    init() {
        // Figures stand under each other in every face.
        func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> Font {
            Font(.monospacedDigitSystemFont(ofSize: size, weight: weight))
        }
        fonts = [
            .title: font(15, .semibold), .section: font(11, .semibold),
            .figure: font(11, .semibold), .body: font(9), .strong: font(9, .semibold),
            .small: font(8), .column: font(8, .semibold),
        ]
    }

    private func font(_ face: Face) -> Font { fonts[face]! }

    func height(_ face: Face) -> CGFloat { font(face).height }

    private func attributed(_ text: String, _ face: Face, _ color: CGColor?) -> CFAttributedString {
        var attributes: [CFString: Any] = [kCTFontAttributeName: font(face).font]
        if let color { attributes[kCTForegroundColorAttributeName] = color }
        return CFAttributedStringCreate(nil, text as CFString, attributes as CFDictionary)
    }

    func width(_ text: String, _ face: Face) -> CGFloat {
        if text.isEmpty { return 0 }
        let line = CTLineCreateWithAttributedString(attributed(text, face, nil))
        return CTLineGetTypographicBounds(line, nil, nil, nil).rounded(.up)
    }

    /// The text in lines no wider than `width`, broken between words where it can be. What goes
    /// past `most` lines ends in an ellipsis, so that a row always fits on a page.
    func lines(_ text: String, _ face: Face, width: CGFloat, most: Int = 24) -> [String] {
        var lines: [String] = []
        for part in text.split(whereSeparator: \.isNewline) {
            let part = String(part)
            let typesetter = CTTypesetterCreateWithAttributedString(attributed(part, face, nil))
            let text = part as NSString
            var start = 0
            while start < text.length {
                let count = max(1, CTTypesetterSuggestLineBreak(typesetter, start, max(width, 8)))
                let range = text.rangeOfComposedCharacterSequences(
                    for: NSRange(location: start, length: count))
                lines.append(
                    text.substring(with: range).trimmingCharacters(in: .whitespaces))
                start = NSMaxRange(range)
                if lines.count > most {
                    lines.removeLast()
                    lines[most - 1] += "…"
                    return lines
                }
            }
        }
        return lines
    }

    enum Side: Sendable { case left, right }

    /// Draws one line with its top at `y` in a context whose y grows downwards. Words wider than
    /// `limit` end in an ellipsis.
    func draw(
        _ text: String, _ face: Face, _ color: CGColor, x: CGFloat, y: CGFloat,
        side: Side = .left, limit: CGFloat? = nil, isStruck: Bool = false, in context: CGContext
    ) {
        guard !text.isEmpty else { return }
        var line = CTLineCreateWithAttributedString(attributed(text, face, color))
        var width = CTLineGetTypographicBounds(line, nil, nil, nil)
        if let limit, width > limit + 0.5 {
            let more = CTLineCreateWithAttributedString(attributed("…", face, color))
            if let cut = CTLineCreateTruncatedLine(line, limit, .end, more) {
                line = cut
                width = CTLineGetTypographicBounds(line, nil, nil, nil)
            }
        }
        let left = side == .left ? x : x - width
        let base = y + font(face).ascent
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = CGPoint(x: left, y: base)
        CTLineDraw(line, context)
        if isStruck {
            let middle = base - CTFontGetXHeight(font(face).font) / 2
            context.setStrokeColor(color)
            context.setLineWidth(0.6)
            context.strokeLineSegments(between: [
                CGPoint(x: left, y: middle), CGPoint(x: left + width, y: middle),
            ])
        }
    }
}
