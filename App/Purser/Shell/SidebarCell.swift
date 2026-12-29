import AppKit
import PurserKit

/// Words on the sidebar. Its material mixes grey ones with what is behind them until they are too
/// faint to read, also with Increase Contrast.
final class SidebarLabel: NSTextField {
    override var allowsVibrancy: Bool { false }
}

/// A row of the sidebar: an icon or a star, a name, and a figure at the right.
final class SidebarCell: NSTableCellView {
    private let title = SidebarLabel(labelWithString: "")
    private let icon = NSImageView()
    private let star = NSImageView()
    private let amount = AmountLabel()
    private let words = SidebarLabel(labelWithString: "")
    private lazy var iconWidth = icon.widthAnchor.constraint(equalToConstant: 20)
    private var symbol: NSImage?
    private var isQuiet = false

    init() {
        super.init(frame: .zero)
        textField = title
        imageView = icon
        title.lineBreakMode = .byTruncatingTail
        title.allowsExpansionToolTips = true
        // The name gives way to the figure, which is never cut.
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.setContentHuggingPriority(.defaultLow, for: .horizontal)
        star.image = NSImage(systemSymbolName: "star.fill", accessibilityDescription: nil)
        star.symbolConfiguration = .init(pointSize: 9, weight: .regular)
        amount.isOnGrey = true
        for view in [star, amount, words] {
            view.setContentCompressionResistancePriority(.required, for: .horizontal)
            view.setContentHuggingPriority(.required, for: .horizontal)
        }
        let stack = NSStackView(views: [icon, star, title, amount, words])
        stack.distribution = .fill
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            // The names line up, however wide their icons are.
            iconWidth,
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    /// The pointer finds the row and not the label under it, which is no element of its own.
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    func show(_ row: SidebarRow, values: Values) {
        title.stringValue = row.title
        symbol = row.symbol.flatMap {
            NSImage(systemSymbolName: $0, accessibilityDescription: nil)
        }
        icon.isHidden = row.symbol == nil
        star.isHidden = !row.isFavorite
        amount.isHidden = true
        words.isHidden = true
        switch row.trailing {
        case .none: break
        case .count(let count):
            words.isHidden = count == 0
            words.stringValue = count.formatted(.number.locale(values.locale))
        case .amount(let money, let currency):
            amount.isHidden = false
            amount.show(money, currency: currency, values: values)
        case .words(let text):
            words.isHidden = false
            words.stringValue = text
        }
        isQuiet = row.route == nil
        applyColors()
        applySize()
        // One sentence in the outline's own cell: the row's parts are not read again one by one.
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(row.spoken(values))
        setAccessibilityChildren([])
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyColors() }
    }

    /// Left to itself, a selected row's text takes a shade of the selection when contrast is
    /// increased in dark, and cannot be read.
    private func applyColors() {
        let selected: NSColor? =
            backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : nil
        title.textColor = selected ?? (isQuiet ? .readableQuiet : .labelColor)
        // The colour is the symbol's own: the sidebar sets its icons' tint itself.
        icon.image =
            selected.flatMap {
                symbol?.withSymbolConfiguration(.init(paletteColors: [$0]))
            } ?? symbol
        star.contentTintColor = selected ?? .controlAccentColor
        words.textColor = selected ?? .readableQuiet
    }

    /// The person chooses the size of every sidebar in System Settings.
    override var rowSizeStyle: NSTableView.RowSizeStyle {
        didSet { applySize() }
    }

    private func applySize() {
        let size: NSControl.ControlSize =
            switch rowSizeStyle {
            case .small: .small
            case .large: .large
            default: .regular
            }
        let full = NSFont.systemFontSize(for: size)
        let points = isQuiet ? max(full - 2, 10) : full
        title.font = .systemFont(ofSize: points, weight: isQuiet ? .semibold : .regular)
        iconWidth.constant = (full * 1.5).rounded()
        words.font = .monospacedDigitSystemFont(ofSize: points, weight: .regular)
        amount.font = words.font
    }
}
