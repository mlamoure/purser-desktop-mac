import AppKit

/// How wide words are in a table's cell.
@MainActor enum TextWidth {
    private static let plain = NSFont.monospacedDigitSystemFont(
        ofSize: NSFont.systemFontSize, weight: .regular)
    private static let bold = NSFont.monospacedDigitSystemFont(
        ofSize: NSFont.systemFontSize, weight: .semibold)
    private static let quiet = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)

    /// What a cell and the label in it leave free beside the words, at both ends together.
    static let margins: CGFloat = 8

    static func figure(_ words: String, bold isBold: Bool) -> CGFloat {
        width(words, isBold ? bold : plain)
    }

    static func small(_ words: String) -> CGFloat { width(words, quiet) }

    private static func width(_ words: String, _ font: NSFont) -> CGFloat {
        (words as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
    }
}
