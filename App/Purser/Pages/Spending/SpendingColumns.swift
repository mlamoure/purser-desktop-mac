import AppKit
import PurserKit

/// The columns of both tables of Spending. Every word is the row's own.
@MainActor enum SpendingColumns {
    static func make(naming title: String, values: Values) -> [TableColumn<SpendingRow>] {
        var name = TableColumn<SpendingRow>("name", title, sortable: true) { row in
            CellContent(row.name, color: isQuiet(row) ? .secondaryLabelColor : nil)
        }
        name.leastWidth = 110
        // A share is the amount's part of the total, so the amount says which is the larger one.
        var share = TableColumn<SpendingRow>("share", "Share", sortable: true) {
            guard let share = $0.share else { return CellContent() }
            return CellContent(share.label, view: ShareView(share))
        }
        share.width = 170
        share.leastWidth = 72
        share.sortsUpFirst = false
        share.order = { compare($0.amount, $1.amount) }
        var change = TableColumn<SpendingRow>("change", "Change", sortable: true) { row in
            CellContent(row.change ?? "", color: .secondaryLabelColor)
        }
        change.width = 230
        // All of "$1,359.99 more than September", in the smallest window too.
        change.leastWidth = 214
        change.sortsUpFirst = false
        change.order = { compare($0.difference, $1.difference) }
        var amount = TableColumn<SpendingRow>("amount", "Amount", kind: .amount, sortable: true) {
            guard let amount = $0.amount else { return CellContent() }
            return CellContent(
                values.money(amount, currency: SpendingRow.currency), copyText: amount.string)
        }
        amount.width = 90
        return [name, share, change, amount]
    }

    private static func isQuiet(_ row: SpendingRow) -> Bool {
        switch row.kind {
        case .note, .own, .payee(nil): true
        case .category, .payee, .total: false
        }
    }

    /// What is not known is under every figure.
    private static func compare(_ a: Money?, _ b: Money?) -> ComparisonResult {
        switch (a?.decimal, b?.decimal) {
        case (let a?, let b?):
            a < b ? .orderedAscending : a > b ? .orderedDescending : .orderedSame
        case (nil, _?): .orderedAscending
        case (_?, nil): .orderedDescending
        case (nil, nil): .orderedSame
        }
    }
}

/// A row's share: a bar as long as it, then the percent.
final class ShareView: NSView {
    private let share: Share
    private let label = NSTextField(labelWithString: "")

    private static let labelWidth: CGFloat = 38
    private static let barHeight: CGFloat = 8

    init(_ share: Share) {
        self.share = share
        super.init(frame: .zero)
        label.stringValue = share.label
        label.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        label.alignment = .right
        // The table's cell speaks for the whole row.
        label.setAccessibilityElement(false)
        label.cell?.setAccessibilityElement(false)
        addSubview(label)
        applyColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    /// The cell passes on what its row is drawn on.
    @objc var backgroundStyle = NSView.BackgroundStyle.normal { didSet { applyColors() } }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        // Made for a row that is selected already.
        if let cell = superview as? NSTableCellView { backgroundStyle = cell.backgroundStyle }
    }

    private var isSelected: Bool { backgroundStyle == .emphasized }

    private func applyColors() {
        label.textColor = isSelected ? .alternateSelectedControlTextColor : .labelColor
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let height = label.intrinsicContentSize.height
        label.frame = NSRect(
            x: bounds.maxX - Self.labelWidth, y: ((bounds.height - height) / 2).rounded(),
            width: Self.labelWidth, height: height)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let room = bounds.width - Self.labelWidth - 8
        guard room > 0 else { return }
        let track = NSRect(
            x: 2, y: ((bounds.height - Self.barHeight) / 2).rounded(), width: room,
            height: Self.barHeight)
        func fill(_ rect: NSRect, _ color: NSColor) {
            color.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2).fill()
        }
        let ink = NSColor.alternateSelectedControlTextColor
        fill(track, isSelected ? ink.withAlphaComponent(0.25) : .quaternarySystemFill)
        // Any share at all can be seen.
        var bar = track
        bar.size.width = max(room * CGFloat(share.width) / 100, 2)
        fill(bar, isSelected ? ink : .controlAccentColor)
    }
}
