import AppKit
import PurserKit

/// The first cell of an account's row: its type's symbol, a star for a favorite, its name, and
/// quiet words for a hidden or a closed one.
final class AccountNameView: NSView {
    private let symbol = NSImageView()
    private let star = NSImageView()
    private let name = NSTextField(labelWithString: "")
    private let badges = NSTextField(labelWithString: "")

    init(_ account: ListedAccount, _ values: Values, change: String? = nil) {
        super.init(frame: .zero)
        let summary = account.summary
        symbol.image = NSImage(
            systemSymbolName: AccountSymbols.name(
                type: summary.type, assetKind: account.assetKind),
            accessibilityDescription: nil)
        symbol.toolTip = values.accountTypeName(summary.type, assetKind: account.assetKind)
        star.image = NSImage(systemSymbolName: "star.fill", accessibilityDescription: nil)
        star.symbolConfiguration = .init(pointSize: 9, weight: .regular)
        star.isHidden = !summary.isFavorite
        name.stringValue = summary.name
        name.lineBreakMode = .byTruncatingTail
        name.allowsExpansionToolTips = true
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let quiet = [account.badges.joined(separator: ", "), change ?? ""].filter { !$0.isEmpty }
        badges.stringValue = quiet.joined(separator: " · ")
        badges.lineBreakMode = .byTruncatingTail
        badges.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        badges.isHidden = quiet.isEmpty
        // The table's cell speaks for the whole row. A control's own cell is what VoiceOver finds.
        for part in [symbol, star, name, badges] as [NSControl] {
            part.setAccessibilityElement(false)
            part.cell?.setAccessibilityElement(false)
        }
        let row = NSStackView(views: [symbol, star, name, badges])
        row.spacing = 5
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        // A cell has no width before the table gives it one.
        let fits = row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -2)
        fits.priority = .defaultHigh
        NSLayoutConstraint.activate([
            symbol.widthAnchor.constraint(equalToConstant: 20),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            fits,
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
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

    private func applyColors() {
        let isSelected = backgroundStyle == .emphasized
        let selected = NSColor.alternateSelectedControlTextColor
        name.textColor = isSelected ? selected : .labelColor
        badges.textColor = isSelected ? selected : .readableQuiet
        symbol.contentTintColor = isSelected ? selected : .secondaryLabelColor
        star.contentTintColor = isSelected ? selected : .controlAccentColor
    }
}
