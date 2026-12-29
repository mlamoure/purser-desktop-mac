import AppKit

/// One line of text in a cell. It draws the text itself: a text field is a control with two layers,
/// and a screen of those cannot be replaced within one frame, as dragging the scroller through
/// 50,000 rows does.
final class TableLabel: NSView {
    private(set) var string = ""
    private var font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
    private var line: CTLine?
    /// The line cut to the label's width, when it does not fit.
    private var cut: CTLine?
    private var lineWidth: CGFloat = 0

    /// Room at both ends, as the system's labels have.
    private static let inset: CGFloat = 2

    var alignment = NSTextAlignment.natural {
        didSet { if alignment != oldValue { needsDisplay = true } }
    }
    var color = NSColor.labelColor {
        didSet { if color != oldValue { needsDisplay = true } }
    }

    var isStruck = false {
        didSet { if isStruck != oldValue { needsDisplay = true } }
    }

    func show(_ string: String, font: NSFont) {
        guard string != self.string || font != self.font else { return }
        self.string = string
        self.font = font
        line = string.isEmpty ? nil : Self.line(string, font)
        lineWidth = line.map { CTLineGetTypographicBounds($0, nil, nil, nil) } ?? 0
        fit()
        needsDisplay = true
    }

    private static func line(_ string: String, _ font: NSFont) -> CTLine {
        // The colour is the one that is set when drawing, so it follows light, dark and selection.
        let fromContext = NSAttributedString.Key(
            kCTForegroundColorFromContextAttributeName as String)
        // A line break in the text would draw as a missing character.
        let flat =
            string.contains(where: \.isNewline)
            ? string.split(whereSeparator: \.isNewline).joined(separator: " ") : string
        return CTLineCreateWithAttributedString(
            NSAttributedString(string: flat, attributes: [.font: font, fromContext: true]))
    }

    /// What is drawn: the whole line, the cut one, or nothing where not even "…" fits.
    var shown: CTLine? { isCut ? cut : line }
    private var isCut = false

    private func fit() {
        let room = bounds.width - 2 * Self.inset
        isCut = lineWidth > room + 0.5
        cut =
            isCut && room > 0
            ? line.flatMap { CTLineCreateTruncatedLine($0, room, .end, Self.line("…", font)) }
            : nil
        // The whole text of a cut cell, under the pointer.
        let help = isCut ? string : nil
        if toolTip != help { toolTip = help }
    }

    override func setFrameSize(_ size: NSSize) {
        let isNew = size.width != frame.width
        super.setFrameSize(size)
        if isNew { fit() }
    }

    override var intrinsicContentSize: NSSize {
        NSSize(
            width: ceil(lineWidth) + 2 * Self.inset,
            height: ceil(font.ascender) + ceil(-font.descender))
    }

    override var baselineOffsetFromBottom: CGFloat { ceil(-font.descender) }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, let line = shown
        else { return }
        let width = isCut ? CTLineGetTypographicBounds(line, nil, nil, nil) : lineWidth
        let left = Self.inset
        let right = bounds.width - Self.inset - width
        let x =
            switch alignment {
            case .right: right
            case .center: (left + right) / 2
            default: userInterfaceLayoutDirection == .rightToLeft ? right : left
            }
        color.setFill()
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: x, y: baselineOffsetFromBottom)
        CTLineDraw(line, context)
        // Core Text draws no line through text.
        guard isStruck else { return }
        let middle = baselineOffsetFromBottom + font.xHeight / 2
        context.fill(CGRect(x: x, y: middle.rounded(), width: width, height: 1))
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? { string }
}
