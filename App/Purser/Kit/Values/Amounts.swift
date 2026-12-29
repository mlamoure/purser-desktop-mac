import AppKit
import PurserKit
import SwiftUI

extension EnvironmentValues {
    /// How this window writes values. The window sets it once the server has told its time zone.
    @Entry var values = Values(locale: .autoupdatingCurrent, timeZone: .autoupdatingCurrent)
}

/// An amount as every page shows it (DESIGN.md §8): how it reads, how it is spoken, and its colour.
struct AmountStyle: Hashable {
    var sign = Values.SignStyle.automatic
    /// Green for money in, only where the web colours it.
    var colorsGains = false
    /// Purser worked it out: `≈ −$95.00`.
    var isEstimate = false
    /// Less than the currency's smallest unit is shown, where rounding would show nothing.
    var showsParts = false
    /// Why there is no amount, in words.
    var reason: String?

    static let plain = AmountStyle()

    fileprivate func text(_ money: Money?, _ currency: String, _ values: Values) -> String {
        if isEstimate { return values.estimate(money, currency: currency, sign: sign) }
        return showsParts
            ? values.nonzeroMoney(money, currency: currency, sign: sign)
            : values.money(money, currency: currency, sign: sign)
    }

    fileprivate func spoken(_ money: Money?, _ currency: String, _ values: Values) -> String {
        guard money != nil else { return reason ?? "not known" }
        return showsParts
            ? values.spokenNonzeroMoney(money, currency: currency, sign: sign)
            : values.spokenMoney(money, currency: currency, sign: sign, estimated: isEstimate)
    }

    /// The system's own colour for the text, or nil where it has no reason to differ. The rounded
    /// text decides: what reads as zero has no sign and no colour.
    func color(_ money: Money?, _ currency: String, _ values: Values) -> NSColor? {
        guard let money, sign != .never else { return money == nil ? .secondaryLabelColor : nil }
        func shown(_ sign: Values.SignStyle) -> String {
            showsParts
                ? values.nonzeroMoney(money, currency: currency, sign: sign)
                : values.money(money, currency: currency, sign: sign)
        }
        if shown(.always) == shown(.never) { return nil }
        if money.isNegative { return .readableRed }
        return colorsGains ? .readableGreen : nil
    }
}

/// An amount in SwiftUI.
struct AmountText: View {
    let money: Money?
    let currency: String
    var style = AmountStyle.plain

    @Environment(\.values) private var values
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        let color = prominence == .increased ? nil : style.color(money, currency, values)
        Text(style.text(money, currency, values))
            .monospacedDigit()
            // Part of an amount reads as another amount, so what is beside it gives way.
            .fixedSize()
            .foregroundStyle(
                color.map { AnyShapeStyle(Color(nsColor: $0)) } ?? AnyShapeStyle(.primary)
            )
            .accessibilityLabel(style.spoken(money, currency, values))
            .help(money == nil ? style.reason ?? "" : "")
    }
}

/// An amount in AppKit: a label for a table's cell or a summary.
final class AmountLabel: NSTextField {
    private var color: NSColor?
    /// Whether what it stands on is darker than a page, as the sidebar is.
    var isOnGrey = false

    override class var cellClass: AnyClass? {
        get { AmountCell.self }
        set {}
    }

    init() {
        super.init(frame: .zero)
        isEditable = false
        isSelectable = false
        isBordered = false
        drawsBackground = false
        alignment = .right
        lineBreakMode = .byTruncatingTail
        allowsExpansionToolTips = true
        font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    func show(_ money: Money?, currency: String, style: AmountStyle = .plain, values: Values) {
        stringValue = style.text(money, currency, values)
        (cell as? AmountCell)?.spoken = style.spoken(money, currency, values)
        toolTip = money == nil ? style.reason : nil
        color = style.color(money, currency, values)
        applyColor()
    }

    /// Red on the selection's colour cannot be read, so a selected row's amount is as its text.
    fileprivate func applyColor() {
        let isSelected = cell?.backgroundStyle == .emphasized
        let own = isOnGrey ? color?.onGreyRow : color
        textColor = isSelected ? .alternateSelectedControlTextColor : own ?? .labelColor
    }
}

private final class AmountCell: NSTextFieldCell {
    /// What VoiceOver says; it asks the cell, not the label.
    var spoken = ""

    override func accessibilityValue() -> Any? { spoken }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { (controlView as? AmountLabel)?.applyColor() }
    }
}
