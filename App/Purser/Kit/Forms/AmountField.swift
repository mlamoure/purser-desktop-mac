import AppKit
import PurserKit

/// An amount of money, typed with the region's separators.
final class AmountField: NSTextField {
    /// Called as the person types, with nil while the text is no amount. Not when `value` is set.
    var onChange: ((Money?) -> Void)?
    var onEditingEnd: (() -> Void)?
    /// What is wrong with the text. An empty field has no problem; whether it may stay empty is the
    /// form's to say.
    private(set) var problem: String?

    var currency: String { didSet { if currency != oldValue { show() } } }
    /// False where the form asks which way the money goes: a sign is then no part of the amount.
    var takesSign = true

    private let values: Values
    private var amount: Money?

    private let places: Int
    /// The server keeps sixteen digits before the point of an amount, and fourteen of a price.
    private var digits: Int { places > 4 ? 14 : 16 }

    /// `places`: how many decimal places the server takes, four or, for a price, ten.
    init(value: Money?, currency: String, places: Int = 4, values: Values) {
        self.currency = currency
        self.places = places
        self.values = values
        amount = value
        super.init(frame: .zero)
        isEditable = true
        isSelectable = true
        isBezeled = true
        drawsBackground = true
        alignment = .right
        usesSingleLineMode = true
        cell?.isScrollable = true
        font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        show()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    /// The amount in the field; nil when it is empty or no amount.
    var value: Money? {
        get { amount }
        set {
            guard newValue != amount else { return }
            amount = newValue
            show()
        }
    }

    override func textDidChange(_ notification: Notification) {
        super.textDidChange(notification)
        read()
        onChange?(amount)
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        // A finished amount reads as every other: "5" becomes "5.00".
        if amount != nil { show() }
        onEditingEnd?()
    }

    private func show() {
        problem = nil
        stringValue = amount.map { values.editable($0, currency: currency) } ?? ""
    }

    private func read() {
        let text = stringValue.trimmingCharacters(in: .whitespaces)
        amount = values.amount(text, currency: currency)
        problem = nil
        guard !text.isEmpty else { return }
        guard let amount else {
            let example = values.editable(Money("1234.50")!, currency: currency)
            problem = "Enter an amount, for example \(example)."
            return
        }
        guard takesSign || !amount.isNegative && !text.contains("+") else {
            let example = values.editable(Money("25.00")!, currency: currency)
            problem = "Enter an amount such as \(example), without a sign."
            self.amount = nil
            return
        }
        let parts = amount.string.drop { $0 == "-" }.split(separator: ".")
        if parts.count == 2, parts[1].count > places {
            problem = "Use at most \(places > 4 ? "ten" : "four") decimal places."
        } else if parts[0].count > digits {
            problem = "Enter a smaller amount."
        }
        if problem != nil { self.amount = nil }
    }
}
