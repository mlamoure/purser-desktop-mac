import Foundation

/// How much of a property is owned, as `GET /accounts/{id}/equity` answers it. Every figure is the
/// server's.
public struct Equity: Decodable, Hashable, Sendable {
    public struct Loan: Decodable, Hashable, Sendable {
        public let account: String
        public let currency: String
        public let owed: Money

        enum CodingKeys: String, CodingKey {
            case currency, owed
            case account = "account_id"
        }
    }

    public struct Parts: Decodable, Hashable, Sendable {
        public let downPayment: Money
        public let principal: Money
        public let changeInValue: Money
        public let improvements: Money

        enum CodingKeys: String, CodingKey {
            case improvements
            case downPayment = "down_payment"
            case principal = "principal_paid_down"
            case changeInValue = "change_in_value"
        }
    }

    public struct Point: Decodable, Hashable, Sendable {
        public let date: LedgerDay
        public let value: Money
        public let owed: Money
    }

    public let currency: String
    public let asOf: LedgerDay
    public let value: Money
    /// Nil when the loans are in another currency than the property.
    public let owed: Money?
    public let equity: Money?
    /// Whole percents.
    public let ownedPercent: String?
    public let loanToValuePercent: String?
    public let parts: Parts?
    public let principalThisYear: Money?
    public let hasLoans: Bool
    public let loans: [Loan]
    public let series: [Point]
    public let followsSchedule: Bool
    public let holdsOwed: Bool

    enum CodingKeys: String, CodingKey {
        case currency, value, owed, equity, loans, series
        case asOf = "as_of"
        case ownedPercent = "owned_percent"
        case loanToValuePercent = "loan_to_value_percent"
        case parts = "breakdown"
        case principalThisYear = "principal_paid_this_year"
        case hasLoans = "has_linked_loans"
        case followsSchedule = "follows_schedule"
        case holdsOwed = "holds_owed"
    }
}

// The web's words (`EquityCard.tsx`).
extension Equity {
    /// An amount with every place that says something: equity may be a fraction of a cent.
    private func money(
        _ money: Money?, _ values: Values, in other: String? = nil,
        sign: Values.SignStyle = .automatic
    ) -> String {
        let places = money.map { $0.decimalPlaces } ?? 0
        return values.money(
            money, currency: other ?? currency, sign: sign, places: places > 2 ? places : nil)
    }

    /// `Value $462,500.00 less Mortgage $284,704.35`: the words, and each loan with its number.
    public func valueWords(_ values: Values) -> String { "Value \(money(value, values))" }

    public func loanWords(_ values: Values, name: (String) -> String?) -> [(
        id: String, lead: String, name: String, owed: String
    )] {
        loans.enumerated().map { index, loan in
            (
                loan.account, index == 0 && owed != nil ? "less" : "·",
                name(loan.account) ?? "Secured loan",
                money(loan.owed, values, in: loan.currency)
            )
        }
    }

    public func equityWords(_ values: Values) -> String? { equity.map { money($0, values) } }

    public func shareWords(_ values: Values) -> String? {
        guard equity != nil, let ownedPercent else { return nil }
        let loan = loanToValuePercent.map { values.percent($0, places: 0) } ?? Values.missing
        return "You own \(values.percent(ownedPercent, places: 0)) · loan to value \(loan)"
    }

    public static let differentCurrencies =
        "The property and its linked loans use different currencies."

    /// What the equity is made of, the total last. Empty when the server cannot tell.
    public func builtFrom(_ values: Values) -> [(label: String, amount: String)] {
        guard let parts else { return [] }
        return [
            ("Down payment", money(parts.downPayment, values)),
            ("Principal paid down", money(parts.principal, values)),
            ("Change in value", money(parts.changeInValue, values, sign: .always)),
            ("Improvements (money put in)", money(parts.improvements, values)),
            ("Equity today", money(equity, values)),
        ]
    }

    public func principalWords(_ values: Values) -> String? {
        principalThisYear.map {
            "In \(String(asOf.year)) you paid down \(money($0, values)) of principal."
        }
    }

    /// What the days ahead on the chart rest on. Nil when it ends today.
    public func futureNote(_ values: Values) -> String? {
        guard let last = series.last, last.date > asOf else { return nil }
        let today = series.first { $0.date == asOf } ?? last
        let isBooked = series.contains { $0.date > asOf && $0.value != today.value }
        let held = values.threshold(last.value, currency: currency)
        let parts = [
            followsSchedule ? "your schedule" : nil,
            holdsOwed ? "loans without terms held at today’s owed balance" : nil,
            isBooked ? "booked value changes" : nil,
            "value \(isBooked ? "then " : "")held at \(held)",
        ]
        return "Lighter after today: " + parts.compactMap(\.self).joined(separator: ", ")
    }
}

/// A property's value over time, split into what is owed and what is owned.
public struct EquityChart: ChartModel {
    public let steps: [ChartStep]
    public let firstStep: Int
    public let bands: [ChartBand]
    public let series: [ChartSeries]
    public let marks: [ChartMark]
    public let summary: String
    public let currency: String
    private let equity: Equity

    public init(_ equity: Equity, values: Values) {
        self.equity = equity
        currency = equity.currency
        let points = equity.series
        steps = points.map { point in
            func row(_ label: String, _ money: Money) -> ChartCard.Row {
                .init(
                    label, values.money(money, currency: equity.currency),
                    spoken: values.spokenMoney(money, currency: equity.currency))
            }
            return ChartStep(
                place: .day(point.date), value: point.value,
                card: ChartCard(
                    title: values.day(point.date),
                    rows: [row("Value", point.value), row("Owed", point.owed)]))
        }
        let past = points.lastIndex { $0.date <= equity.asOf } ?? 0
        firstStep = past

        func split(_ part: ArraySlice<Equity.Point>, isAhead: Bool) -> [ChartBand] {
            guard part.count > 1 else { return [] }
            return [
                ChartBand(
                    part.map { .init(.day($0.date), low: .zero, high: $0.owed) },
                    tone: .secondary, isAhead: isAhead),
                ChartBand(
                    part.map {
                        // A loan can be larger than what it is on.
                        .init(
                            .day($0.date), low: min($0.owed, $0.value),
                            high: max($0.owed, $0.value))
                    }, tone: .positive, isAhead: isAhead),
            ]
        }
        bands =
            points.isEmpty
            ? [] : split(points[...past], isAhead: false) + split(points[past...], isAhead: true)
        series = [
            ChartSeries(
                id: "owed", name: "Owed", points: points.map { ChartPoint(.day($0.date), $0.owed) },
                style: .steps(dash: []), tone: .secondary)
        ]
        var marks: [ChartMark] = []
        if points.indices.contains(past) {
            marks.append(
                ChartMark(
                    .today, at: .day(equity.asOf), value: points[past].value, label: "Today",
                    tone: .positive))
        }
        if let last = points.last, last.date > equity.asOf {
            marks.append(
                ChartMark(.event, at: .day(last.date), value: last.owed, tone: .secondary))
        }
        self.marks = marks
        summary =
            "Property value split into equity and owed from \(values.day(points.first?.date)) "
            + "through \(values.day(points.last?.date))"
    }

    public var title: String { "Equity" }
    public var emptyReason: String? { equity.series.isEmpty ? Equity.differentCurrencies : nil }
    public var tiles: [ChartTile] { [] }
    public var legend: [LegendKey] {
        [
            LegendKey("Equity", swatch: .band, tone: .positive),
            LegendKey("Owed", swatch: .band, tone: .secondary),
        ]
    }
}
