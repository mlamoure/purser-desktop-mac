import AppKit

/// A row: the system's, with the tint of a change that just arrived.
final class TableRowView: NSTableRowView {
    static let identifier = NSUserInterfaceItemIdentifier("table.row")
    /// Of a row with lines under it.
    static let opening = NSUserInterfaceItemIdentifier("table.row.opening")

    /// What stands under the fields of an edited row. A cell holds it, beyond its own edge.
    weak var below: NSView? { didSet { below?.applyNoteColors() } }
    private var tint: NSView?

    override var isSelected: Bool { didSet { applyColors() } }
    override var isEmphasized: Bool { didSet { applyColors() } }

    /// The cells hear of the accent colour under them, and not of the grey.
    private func applyColors() {
        below?.applyNoteColors()
        for case let cell as TableCellView in subviews { cell.applyColors() }
    }

    override func layout() {
        super.layout()
        tint?.frame = bounds
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if let below, let holder = below.superview, let superview, below.isDescendant(of: self),
            let hit = below.hitTest(holder.convert(point, from: superview))
        {
            return hit
        }
        return super.hitTest(point)
    }

    /// Tints the row for the rest of its glow. `elapsed` is above zero for a row that scrolled
    /// back into view.
    func glow(elapsed: TimeInterval, of duration: TimeInterval, fades: Bool) {
        endGlow()
        let tint = TintView(frame: bounds)
        addSubview(tint, positioned: .below, relativeTo: subviews.first)
        self.tint = tint
        self.fades = fades
        guard fades, let layer = tint.layer else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = duration
        fade.timeOffset = elapsed
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        fade.fillMode = .forwards
        fade.isRemovedOnCompletion = false
        layer.add(fade, forKey: "glow")
    }

    func endGlow() {
        tint?.removeFromSuperview()
        tint = nil
    }

    var isGlowing: Bool { tint != nil }
    private(set) var fades = false
}

/// A wash of the accent colour that follows light, dark and the person's accent.
private final class TintView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor =
            NSColor.controlAccentColor.withAlphaComponent(0.25).cgColor
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
