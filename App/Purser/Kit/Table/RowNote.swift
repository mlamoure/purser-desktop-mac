import AppKit

/// Words under the fields of an edited row. The row is selected and so lies on the accent colour,
/// where red and grey cannot be read: there the words are as the row's text.
final class RowNote: NSTextField {
    /// Its colour away from the selection.
    var color = NSColor.secondaryLabelColor { didSet { applyColor() } }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyColor()
    }

    fileprivate func applyColor() {
        var row = superview
        while let view = row, !(view is NSTableRowView) { row = view.superview }
        let isOnAccent = (row as? NSTableRowView)?.interiorBackgroundStyle == .emphasized
        textColor = isOnAccent ? .alternateSelectedControlTextColor : color
    }
}

extension NSView {
    /// After the row they are in was selected, or its window went to the back.
    func applyNoteColors() {
        for view in subviews {
            (view as? RowNote)?.applyColor()
            view.applyNoteColors()
        }
    }
}
