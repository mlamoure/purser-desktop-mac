import Foundation

/// Reading and writing an amount in a text field, with the region's separators.
extension Values {
    /// An amount to edit: `1234.50`, or `1234,50` in Germany. Never rounded, so an amount saved
    /// without a change is the same amount.
    public func editable(_ money: Money, currency: String) -> String {
        let places = max(Self.minorUnits(currency.uppercased()), money.decimalPlaces)
        return money.rounded(to: places).decimal.formatted(
            Decimal.FormatStyle(locale: locale).grouping(.never)
                .precision(.fractionLength(places)))
    }

    /// What was read of a number that is typed, to stand beside its field: `1875` for `1.875` in
    /// Germany. Without thousands separators, or a slip would be written back as it was typed. With a
    /// currency it is an amount, without one a number of shares.
    public func asRead(_ number: Money, currency: String? = nil) -> String {
        currency.map { editable(number, currency: $0) } ?? editableQuantity(number)
    }

    /// The unit of a percentage, in the place of a currency.
    public static let percentSign = "%"

    /// A percentage a person typed, with or without its sign.
    func typedPercentage(_ typed: String) -> Money? { amount(typed, currency: Self.percentSign) }

    /// What a message gives as an example, with the region's own separator: `1234,50` in Germany.
    var exampleAmount: String { example("1234.50") }
    func example(_ amount: String) -> String { editable(Money(amount)!, currency: "USD") }
    var exampleRate: String { editable(Money("6.375")!, currency: Self.percentSign) }

    /// The amount a person typed. Nil when it is none, or could be read in two ways: `12.50` where
    /// a point separates thousands is not guessed at. A percentage has no thousands: there `1.875`
    /// would be a slip for `1,875`, and a thousand times too much.
    public func amount(_ typed: String, currency: String) -> Money? {
        // Compatibility forms bring together what looks alike: full-width digits, and the several
        // spaces that separate thousands.
        var text = typed.precomposedStringWithCompatibilityMapping.trimmed
        var isNegative = false
        func takeSign() {
            guard let first = text.first, "-\u{2212}\u{2013}+".contains(first) else { return }
            isNegative = first != "+"
            text = String(text.dropFirst()).trimmed
        }
        takeSign()
        for name in currencyNames(currency) {
            if text.hasPrefix(name) {
                text = String(text.dropFirst(name.count)).trimmed
                break
            }
            if text.hasSuffix(name) {
                text = String(text.dropLast(name.count)).trimmed
                break
            }
        }
        // "$-5" as well as "-$5", but not "-$-5".
        if !isNegative { takeSign() }

        // Some regions write money with separators of its own, as Austria and French-speaking
        // Switzerland do, and what the app shows can be pasted here.
        let groups = currency != Self.percentSign
        let sizes = Set(separators.compactMap { size(text, $0, groups: groups) })
        guard sizes.count == 1, let size = sizes.first else { return nil }
        return Money(isNegative ? "-\(size.string)" : size.string)
    }

    private struct Separators: Hashable {
        let point: String
        let group: String
    }

    /// Those of a number and those of money: the same in most regions.
    private var separators: Set<Separators> {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .currency
        let number = Separators(
            point: locale.decimalSeparator ?? ".", group: locale.groupingSeparator ?? "")
        return [
            number,
            Separators(
                point: formatter.currencyDecimalSeparator ?? number.point,
                group: formatter.currencyGroupingSeparator ?? number.group),
        ]
    }

    /// The amount without its sign, as one set of separators reads it.
    private func size(_ text: String, _ separators: Separators, groups: Bool) -> Money? {
        let parts = text.components(separatedBy: separators.point)
        guard parts.count <= 2,
            let whole = groups ? ungrouped(parts[0], separators.group) : parts[0]
        else { return nil }
        let fraction = parts.count == 2 ? parts[1] : ""
        guard let digits = Self.digits(whole), let places = Self.digits(fraction),
            !(digits.isEmpty && places.isEmpty)
        else { return nil }
        return Money("\(digits.isEmpty ? "0" : digits)\(places.isEmpty ? "" : ".")\(places)")
    }

    /// The whole part without its thousands separators. Nil when they are not where the region
    /// puts them.
    private func ungrouped(_ text: String, _ separator: String) -> String? {
        var separator = separator.precomposedStringWithCompatibilityMapping
        guard !separator.isEmpty else { return text }
        var text = text
        if separator == "\u{2019}" || separator == "'" {
            separator = "'"
            text = text.replacing("\u{2019}", with: "'")
        }
        let groups = text.components(separatedBy: separator)
        if groups.count == 1 { return text }
        // Nobody writes 875 as "0.875": it is a decimal with another region's separator.
        guard groups[0].first?.wholeNumberValue != 0 else { return nil }
        let sizes = Self.groupSizes(locale)
        for (place, group) in groups.reversed().enumerated() {
            let size = place == 0 ? sizes.first : sizes.others
            let isFirst = place == groups.count - 1
            guard isFirst ? (1...size).contains(group.count) : group.count == size else {
                return nil
            }
        }
        return groups.joined()
    }

    /// Three, and two for the groups after the first in India.
    private static func groupSizes(_ locale: Locale) -> (first: Int, others: Int) {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        let first = formatter.groupingSize > 0 ? formatter.groupingSize : 3
        let others = formatter.secondaryGroupingSize
        return (first, others > 0 ? others : first)
    }

    /// The ways to write this currency, longest first.
    private func currencyNames(_ currency: String) -> [String] {
        let code = currency.uppercased()
        let symbols = [locale, Locale(identifier: "en_US")].map { locale in
            let formatter = NumberFormatter()
            formatter.locale = locale
            formatter.numberStyle = .currency
            formatter.currencyCode = code
            return formatter.currencySymbol ?? code
        }
        // "$" for any dollar: it is what the keyboard has.
        let last = symbols.compactMap { $0.last.map(String.init) }.filter {
            $0.rangeOfCharacter(from: .symbols) != nil
        }
        return Set(symbols + last + [code]).filter { !$0.isEmpty }
            .map { $0.precomposedStringWithCompatibilityMapping }
            .sorted { ($1.count, $0) < ($0.count, $1) }
    }

    /// Western digits, whatever the script. Nil when there is anything else.
    private static func digits(_ text: String) -> String? {
        var digits = ""
        for character in text {
            guard let value = character.wholeNumberValue, (0...9).contains(value) else {
                return nil
            }
            digits.append(String(value))
        }
        return digits
    }
}

extension String {
    fileprivate var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
