import AppKit

/// What is under the pointer while many rows are dragged: how many there are, as the system's own
/// count says for a few. An item for each of 50,000 rows would hold the drag up.
@MainActor enum TableDragLabel {
    /// As many as go along as rows of their own.
    static let rows = 200

    static func show(_ words: String, on session: NSDraggingSession, at point: NSPoint) {
        let image = image(words)
        let frame = NSRect(
            x: point.x + 12, y: point.y - image.size.height - 4, width: image.size.width,
            height: image.size.height)
        // Without a view the frames are the screen's.
        session.enumerateDraggingItems(
            options: [], for: nil, classes: [NSPasteboardItem.self], searchOptions: [:]
        ) { item, _, _ in item.setDraggingFrame(frame, contents: image) }
    }

    static func image(_ words: String) -> NSImage {
        let text = NSAttributedString(
            string: words,
            attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.systemFontSize),
                .foregroundColor: NSColor.alternateSelectedControlTextColor,
            ])
        let size = text.size()
        let whole = NSSize(width: ceil(size.width) + 20, height: ceil(size.height) + 8)
        return NSImage(size: whole, flipped: false) { frame in
            NSColor.selectedContentBackgroundColor.setFill()
            NSBezierPath(roundedRect: frame, xRadius: 6, yRadius: 6).fill()
            text.draw(at: NSPoint(x: 10, y: 4))
            return true
        }
    }
}
