import Foundation
import PurserAPI

/// How far back an investment figure looks.
public enum InvestmentPeriod: String, CaseIterable, Codable, Sendable {
    case month = "1m"
    case threeMonths = "3m"
    case sixMonths = "6m"
    case yearToDate = "ytd"
    case year = "1y"
    case threeYears = "3y"
    case fiveYears = "5y"
    case all

    /// `1M`, `YTD`, `All`
    public func label(_ values: Values) -> String { values.choice(.chartRange, rawValue) }

    /// `past year`, for the label of a figure.
    fileprivate var words: String {
        switch self {
        case .month: "past month"
        case .threeMonths: "past 3 months"
        case .sixMonths: "past 6 months"
        case .yearToDate: "this year"
        case .year: "past year"
        case .threeYears: "past 3 years"
        case .fiveYears: "past 5 years"
        case .all: ""
        }
    }
}

typealias PerfRead = Components.Schemas.InvestmentPerformanceOut
typealias PerfRate = Components.Schemas.PerfRateOut

/// The words of the figures of investments. The server works out every figure.
extension Values {
    /// Shares and units with every decimal place they have, which can be ten.
    func quantity(_ text: String?) -> String {
        guard let text else { return Self.missing }
        guard let amount = Money(text) else { return text }
        return amount.decimal.formatted(
            Decimal.FormatStyle(locale: locale).precision(.fractionLength(0...10)))
    }

    /// The same in a field.
    func editableQuantity(_ amount: Money) -> String {
        amount.decimal.formatted(
            Decimal.FormatStyle(locale: locale).grouping(.never)
                .precision(.fractionLength(0...10)))
    }

    /// `12.5%`, from a percent the server sent, without zeros that add nothing.
    func plainPercent(_ text: String?, sign: Bool = false) -> String {
        guard let text, let percent = Money(text) else { return text ?? Self.missing }
        let words = self.percent(text, places: percent.decimalPlaces)
        return sign && !percent.isNegative && !percent.isZero ? "+" + words : words
    }

    /// `8.12% a year`, or `8.12%/yr` in a table.
    func rate(_ rate: PerfRate?, short: Bool = false) -> String {
        guard let value = rate?.value else { return Self.missing }
        let isYearly = rate?.basis.value1 == .yearly
        return plainPercent(value) + (isYearly ? short ? "/yr" : " a year" : "")
    }

    /// What that rate is measured over: `a year`, or `whole period`.
    func basis(_ rate: PerfRate?) -> String? {
        guard let rate, rate.value != nil else { return nil }
        return rate.basis.value1 == .yearly ? "a year" : "whole period"
    }

    /// `+1.3 pts`
    func points(_ text: String?) -> String {
        guard let text, let points = Money(text) else { return Self.missing }
        let digits = points.decimal.formatted(
            Decimal.FormatStyle(locale: locale).precision(.fractionLength(0...4)))
        return (points.isNegative || points.isZero ? "" : "+") + digits + " pts"
    }

    /// `+8.1%`, from a growth the server sent as a fraction.
    func growth(_ growth: Money) -> String {
        growth.decimal.formatted(
            Decimal.FormatStyle.Percent(locale: locale).precision(.fractionLength(0...1))
                .rounded(rule: .toNearestOrAwayFromZero)
                .sign(strategy: .always(includingZero: false)))
    }

    /// `in the past year`, `since Mar 3, 2025`, and for an earlier day `in the year to …`.
    func phrase(
        _ period: InvestmentPeriod, of read: Components.Schemas.PerfPeriodOut, asOf: Bool
    ) -> String {
        let end = day(LedgerDay(read.end))
        if period == .all || read.clampedFrom != nil {
            let start = day(LedgerDay(read.start))
            return asOf ? "from \(start) to \(end)" : "since \(start)"
        }
        guard asOf else {
            return period == .yearToDate ? period.words : "in the \(period.words)"
        }
        return switch period {
        case .yearToDate: "in \(read.end.prefix(4)) to \(end)"
        default: "in the \(period.words.dropFirst("past ".count)) to \(end)"
        }
    }

    /// `past year`, `since Mar 3, 2025`: the period in a figure's label.
    func label(_ period: InvestmentPeriod, of read: Components.Schemas.PerfPeriodOut) -> String {
        period == .all || read.clampedFrom != nil
            ? "since \(day(LedgerDay(read.start)))" : period.words
    }

    /// `after $6,000.00 you added`: what a gain does not count.
    func added(_ text: String, currency: String) -> String {
        guard let added = Money(text), !added.isZero else { return "with no money added" }
        let size = money(added, currency: currency, sign: .never)
        return "after \(size) you \(added.isNegative ? "took out" : "added")"
    }

    /// `named by you`, `named by the capture of Mar 3, 2025`. Nil for what has no name.
    func named(by source: String?, on day: LedgerDay?) -> String? {
        guard let source else { return nil }
        if source == "person" { return "named by you" }
        return day.map { "named by the capture of \(self.day($0))" } ?? "named when it was recorded"
    }

    /// The household's day a moment falls on.
    func ledgerDay(_ moment: Date) -> LedgerDay? {
        LedgerDay(
            moment.formatted(
                Date.ISO8601FormatStyle(timeZone: timeZone).year().month().day()
                    .dateSeparator(.dash)))
    }

    /// `S&P 500 (SPY)`, or the symbol alone.
    func benchmark(_ symbol: String) -> String {
        if symbol == "mix:target" { return "Your target mix" }
        let names = [
            "SPY": "S&P 500", "VTI": "Total US market", "VT": "Total world", "BND": "US bonds",
            "QQQ": "Nasdaq-100",
        ]
        return names[symbol].map { "\($0) (\(symbol))" } ?? symbol
    }
}

extension Money {
    init?(_ text: String?) {
        guard let text, let money = Money(text) else { return nil }
        self = money
    }

    static let nothing = Money("0")!
}
