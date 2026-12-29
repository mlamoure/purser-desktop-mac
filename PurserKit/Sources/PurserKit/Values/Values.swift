import Foundation
import Synchronization

/// Writes every value the app shows. A page passes a server field through here and shows what
/// comes back; it never prints a field itself (DESIGN.md §8).
///
/// The words are the web app's. Numbers, money and dates follow `locale`, the Mac's Language &
/// Region; the currency is always the value's own.
///
///     let values = Values(locale: .autoupdatingCurrent, timeZone: household)
///     values.money(Money("-83.1200"), currency: "USD")   // -$83.12, or -83,12 $ in Germany
///     values.choice(.accountType, "credit_card")         // Credit card
public struct Values: Sendable {
    public let locale: Locale
    /// Where a moment in time falls on the clock: the household's zone, as `GET /clock` gives it.
    public let timeZone: TimeZone

    public init(locale: Locale, timeZone: TimeZone) {
        self.locale = locale
        self.timeZone = timeZone
    }

    /// What a value nobody knows shows.
    public static let missing = "—"

    /// The code of an amount whose currency is not known, as ISO 4217 has it: the number alone.
    public static let unknownCurrency = "XXX"

    public enum SignStyle: Sendable {
        /// A minus sign on a negative amount.
        case automatic
        /// A sign on every amount but zero: a change, a variance.
        case always
        /// The size alone, where the words carry the direction.
        case never
    }
}

// MARK: Money

extension Values {
    /// An amount in its currency, rounded half away from zero. `places` replaces the currency's
    /// own number of decimal places.
    public func money(
        _ money: Money?, currency: String, sign: SignStyle = .automatic, places: Int? = nil
    ) -> String {
        guard let money else { return Self.missing }
        let code = Self.code(currency)
        let places = places ?? Self.minorUnits(code)
        // Rounded first: an amount that rounds to zero has no sign.
        let rounded = money.rounded(to: places).decimal
        guard Self.isCode(code), code != Self.unknownCurrency else {
            let number = rounded.formatted(
                Decimal.FormatStyle(locale: locale).precision(.fractionLength(places))
                    .sign(strategy: sign.number))
            // The formatter would leave out a code that is none. The value must not lose it.
            return code == Self.unknownCurrency ? number : "\(code) \(number)"
        }
        return rounded.formatted(
            Decimal.FormatStyle.Currency(code: code, locale: locale)
                .precision(.fractionLength(places)).sign(strategy: sign.currency))
    }

    /// A short amount for a chart's axis: `$950`, `$12.3K`, `-$1.25M`.
    public func compactMoney(_ money: Money, currency: String) -> String {
        let size = money.isNegative ? money.negated : money
        let places = size < Self.thousand ? 0 : size < Self.million ? 1 : 2
        let shown = size < Self.thousand ? money.rounded(to: 0) : money
        return shown.decimal.formatted(
            Decimal.FormatStyle.Currency(code: Self.code(currency), locale: locale)
                .notation(.compactName).precision(.fractionLength(0...places))
                .rounded(rule: .toNearestOrAwayFromZero))
    }

    /// The labels of an axis with lines at these amounts: short, but with as many places as it
    /// takes to tell the lines apart.
    public func axisMoney(_ amounts: [Money], currency: String) -> [String] {
        let short = amounts.map { compactMoney($0, currency: currency) }
        let sizes = amounts.map(\.decimal)
        guard let low = sizes.min(), let high = sizes.max() else { return short }
        let isLarge = max(low.magnitude, high.magnitude) >= Self.thousand.decimal
        if isLarge, Set(short).count == Set(sizes).count { return short }
        // A label is off by a fiftieth of the axis at most. One amount alone has no axis: what it
        // is off by is measured by the amount.
        let span = low == high ? high.magnitude / 4 : high - low
        let enough = (0...10).first { places in
            sizes.allSatisfy { ($0.rounded(to: places) - $0).magnitude * 50 <= span }
        }
        let places = enough ?? 10
        if places == 0, !isLarge { return short }
        let shown = places == 0 ? 0 : max(places, Self.minorUnits(Self.code(currency)))
        return amounts.map { money($0, currency: currency, places: shown) }
    }

    /// An amount as VoiceOver should say it: `minus $5.00`, `estimated minus $95.00`.
    public func spokenMoney(
        _ money: Money?, currency: String, sign: SignStyle = .automatic, estimated: Bool = false,
        places: Int? = nil
    ) -> String {
        guard let money else { return "not known" }
        let rounded = money.rounded(to: places ?? Self.minorUnits(Self.code(currency)))
        let size = self.money(money, currency: currency, sign: .never, places: places)
        var words = estimated ? ["estimated"] : []
        if sign != .never, rounded.isNegative { words.append("minus") }
        if sign == .always, !rounded.isNegative, !rounded.isZero { words.append("plus") }
        return (words + [size]).joined(separator: " ")
    }

    /// An amount Purser estimates: `≈ −$95.00`.
    public func estimate(_ money: Money?, currency: String, sign: SignStyle = .automatic)
        -> String
    {
        guard let money else { return Self.missing }
        let text = self.money(money, currency: currency, sign: sign)
        // A money text has a hyphen only where its minus sign is.
        return "≈ " + text.replacing("-", with: "\u{2212}", maxReplacements: 1)
    }

    /// The price of one coin: as many decimal places as it carries, up to ten, so that a coin
    /// worth a fraction of a cent does not show as nothing.
    public func coinPrice(_ price: Money?, currency: String) -> String {
        guard let price else { return Self.missing }
        let places = max(Self.minorUnits(Self.code(currency)), price.decimalPlaces)
        return money(price, currency: currency, places: min(10, places))
    }

    /// A limit a person set, without cents when it has none: `$500`, `$12.50`.
    public func threshold(_ limit: Money?, currency: String) -> String {
        guard let limit else { return Self.missing }
        let places =
            limit.decimalPlaces == 0
            ? 0 : max(Self.minorUnits(Self.code(currency)), limit.decimalPlaces)
        return money(limit, currency: currency, places: places)
    }

    /// An amount that is not zero never reads as zero: `$0.0012`.
    public func nonzeroMoney(_ money: Money?, currency: String, sign: SignStyle = .automatic)
        -> String
    {
        self.money(
            money, currency: currency, sign: sign, places: Self.nonzeroPlaces(money, currency))
    }

    /// Four, where the currency's own places would show nothing of the amount.
    private static func nonzeroPlaces(_ money: Money?, _ currency: String) -> Int? {
        guard let money, !money.isZero else { return nil }
        return money.rounded(to: minorUnits(code(currency))).isZero ? 4 : nil
    }

    /// The same, as VoiceOver should say it.
    public func spokenNonzeroMoney(
        _ money: Money?, currency: String, sign: SignStyle = .automatic
    ) -> String {
        spokenMoney(
            money, currency: currency, sign: sign, places: Self.nonzeroPlaces(money, currency))
    }

    /// A change since the period before: `$46.30 more than November`.
    public func change(_ difference: Money?, currency: String, from previous: String) -> String {
        guard let difference else { return Self.missing }
        let rounded = difference.rounded(to: Self.minorUnits(Self.code(currency)))
        if rounded.isZero { return "the same as \(previous)" }
        let size = money(difference, currency: currency, sign: .never)
        return "\(size) \(rounded.isNegative ? "less" : "more") than \(previous)"
    }

    private static let thousand = Money("1000")!
    private static let million = Money("1000000")!

    private static func code(_ currency: String) -> String {
        let code = currency.trimmingCharacters(in: .whitespaces).uppercased()
        // The ledger's default, as in the web app.
        return code.isEmpty ? "USD" : code
    }

    private static func isCode(_ code: String) -> Bool {
        code.utf8.count == 3 && code.utf8.allSatisfy { (0x41...0x5A).contains($0) }
    }

    private static let units = Mutex<[String: Int]>([:])

    /// The decimal places a currency has: 2 for dollars, 0 for yen.
    static func minorUnits(_ code: String) -> Int {
        guard isCode(code), code != unknownCurrency else { return 2 }
        return units.withLock { known in
            if let places = known[code] { return places }
            let formatter = NumberFormatter()
            formatter.locale = Locale(identifier: "en_US")
            formatter.numberStyle = .currency
            formatter.currencyCode = code
            known[code] = formatter.maximumFractionDigits
            return formatter.maximumFractionDigits
        }
    }
}

extension Values.SignStyle {
    fileprivate var currency: CurrencyFormatStyleConfiguration.SignDisplayStrategy {
        switch self {
        case .automatic: .automatic
        case .always: .always(showZero: false)
        case .never: .never
        }
    }

    fileprivate var number: NumberFormatStyleConfiguration.SignDisplayStrategy {
        switch self {
        case .automatic: .automatic
        case .always: .always(includingZero: false)
        case .never: .never
        }
    }
}

extension Decimal {
    /// Half away from zero.
    func rounded(to places: Int) -> Decimal {
        var exact = self
        var result = Decimal()
        NSDecimalRound(&result, &exact, places, .plain)
        return result
    }
}

extension Money {
    /// The decimal places that say something: 2 for `12.3400`, 0 for `5.0000`.
    var decimalPlaces: Int {
        guard let point = string.firstIndex(of: ".") else { return 0 }
        let digits = string[string.index(after: point)...]
        return digits.count - digits.reversed().prefix { $0 == "0" }.count
    }
}

// MARK: Numbers

/// A part of a whole: its words and the length of its bar.
public struct Share: Hashable, Sendable {
    /// `58%`, or `<1%` for a part that is there but rounds to nothing.
    public let label: String
    /// 0 to 100.
    public let width: Int
}

extension Values {
    /// Shares and units: up to six decimal places, none that add nothing.
    public func units(_ value: String?) -> String {
        number(value) {
            $0.rounded(to: 6).decimal.formatted(
                Decimal.FormatStyle(locale: locale).precision(.fractionLength(0...6)))
        }
    }

    /// `percent("23.7807", places: 2)` is `23.78%`. The server's percents are out of a hundred.
    public func percent(_ value: String, places: Int) -> String {
        number(value) { percent($0.rounded(to: places).decimal, places: places) }
    }

    /// `percent(67)` is `67%`: a whole percent.
    public func percent(_ value: Int) -> String { percent(Decimal(value), places: 0) }

    /// `92%`, from a fraction of one, half away from zero.
    func percent(ofOne fraction: Decimal) -> String {
        percent((fraction * 100).rounded(to: 0), places: 0)
    }

    private func percent(_ value: Decimal, places: Int) -> String {
        value.formatted(
            Decimal.FormatStyle.Percent(locale: locale).scale(1)
                .precision(.fractionLength(places)))
    }

    /// A share the server worked out, in whole percent. `part` is the amount it stands for.
    public func share(_ percent: Int?, of part: Money?) -> Share? {
        guard let percent else { return nil }
        let isThere = part.map { !$0.isNegative && !$0.isZero } ?? false
        let hidden = percent == 0 && isThere
        return Share(
            label: hidden
                ? "<" + self.percent(1, places: 0) : self.percent(Decimal(percent), places: 0),
            width: min(100, max(0, percent)))
    }

    /// `1 transaction`, `1,204 transactions`.
    public func count(_ number: Int, _ one: String, _ many: String) -> String {
        let digits = number.formatted(IntegerFormatStyle<Int>(locale: locale))
        return "\(digits) \(number == 1 ? one : many)"
    }

    /// A number the server sent as a string. One this app cannot read shows as it came, so that a
    /// wrong value is seen and not hidden.
    private func number(_ value: String?, _ format: (Money) -> String) -> String {
        guard let text = value?.trimmingCharacters(in: .whitespaces), !text.isEmpty else {
            return Self.missing
        }
        return Money(text).map(format) ?? text
    }
}
