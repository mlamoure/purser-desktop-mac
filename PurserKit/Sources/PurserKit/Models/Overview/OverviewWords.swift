import Foundation
import PurserAPI

// What the Overview says besides its rows, in the web's words. No figure is worked out here: each
// is one the server sent.

extension Values {
    /// `Sunday, December 13, 2026`: the page's day.
    public func weekdayDate(_ day: LedgerDay) -> String {
        day.start.formatted(
            Date.FormatStyle(locale: locale, calendar: calendar(.gmt), timeZone: .gmt)
                .weekday(.wide).month(.wide).day().year())
    }
}

/// The active budget's spending beside its target: "Budget: $820.00 of $1,200.00, $380.00 left".
public struct BudgetLine: Hashable, Sendable {
    /// Up to what is left or over, which has its own colour.
    public let start: String
    public let rest: String
    public let isOver: Bool

    public var text: String { start + rest }

    /// Nil when an amount is missing or no decimal.
    init?(_ expense: Components.Schemas.BudgetExpenseTotalsOut, values: Values) {
        guard let actual = Money(expense.actual), let budget = Money(expense.budget),
            let variance = Money(expense.variance)
        else { return nil }
        func money(_ amount: Money, _ sign: Values.SignStyle = .automatic) -> String {
            values.money(amount, currency: "USD", sign: sign)
        }
        // The server's variance is the budget less the actual.
        isOver = variance.isNegative
        start = "Budget: \(money(actual)) of \(money(budget)), "
        rest = isOver ? "\(money(variance, .never)) over" : "\(money(variance)) left"
    }
}

/// How low a checking account gets in the days ahead, or what stopped the read.
public struct ForecastLine: Hashable, Sendable, Identifiable {
    public let account: AccountSummary
    public let text: String
    /// It falls below zero or its minimum, or could not be read.
    public let isWarning: Bool

    public var id: String { account.id }

    init(failed account: AccountSummary, _ error: PurserError) {
        self.account = account
        text = "Could not load the \(account.name) forecast: \(ErrorWords(error).sentence)"
        isWarning = true
    }

    /// Nil when the read has no lowest day.
    init?(_ account: AccountSummary, _ read: BalanceRead, days: Int, values: Values) {
        guard let low = read.tiles.lowest else { return nil }
        self.account = account
        func money(_ amount: Money?) -> String { values.money(amount, currency: account.currency) }
        // Each line the forecast crosses, by day; the minimum before zero on one day.
        let crossed = read.alerts.filter { $0.kind == .belowMinimum || $0.kind == .belowZero }
            .sorted {
                ($0.date, $0.kind == .belowMinimum ? 0 : 1)
                    < ($1.date, $1.kind == .belowMinimum ? 0 : 1)
            }
        func line(_ alert: BalanceRead.Alert) -> String {
            alert.kind == .belowZero
                ? "below zero" : "below its minimum balance of \(money(alert.threshold))"
        }
        let now = crossed.filter(\.opening).map(line)
        let ahead = crossed.filter { !$0.opening }.map { "\(line($0)) on \(values.day($0.date))" }
        var words: [String] = []
        if !now.isEmpty { words.append("is \(now.joined(separator: " and ")) now") }
        if !ahead.isEmpty { words.append("falls \(ahead.joined(separator: " and "))") }
        isWarning = !words.isEmpty
        text =
            words.isEmpty
            ? "\(account.name) stays above \(money(low.value)) for the next \(days) days."
            : "\(account.name) \(words.joined(separator: " and ")), lowest \(money(low.value))"
                + " on \(values.day(low.date))."
    }
}

/// Net worth as it would be if every stock award vested.
public struct UnvestedStock: Hashable, Sendable {
    /// "Including unvested" and "Assets including unvested".
    public let netWorth: Money?
    public let assets: Money?
    /// "Valuation incomplete", "Stale prices: ACME."
    public let warnings: [String]
    /// "Unvested stock: $12,000.00"
    public let summary: String
    public let details: [String]

    /// Nil without awards: the page then says nothing of them.
    init?(_ read: Components.Schemas.PotentialNetWorthOut, values: Values) {
        if read.complete, read.unvestedAwards == 0 { return nil }
        func money(_ amount: String?) -> String {
            values.money(amount.flatMap(Money.init), currency: "USD")
        }
        netWorth = read.potentialNetWorth.flatMap(Money.init)
        assets = read.potentialAssets.flatMap(Money.init)
        summary = "Unvested stock: \(money(read.unvestedValue))"
        var warnings: [String] = []
        if !read.complete { warnings.append("Valuation incomplete") }
        if !read.stalePriceSymbols.isEmpty {
            warnings.append("Stale prices: \(read.stalePriceSymbols.joined(separator: ", ")).")
        }
        self.warnings = warnings

        var details = [
            "If all captured awards vest, at recorded stock prices and before tax withholding."
        ]
        if !read.complete {
            var known = ["Known priced awards: \(money(read.knownUnvestedValue))."]
            if read.unknownQuantityAwards > 0 {
                let awards = values.count(read.unknownQuantityAwards, "award has", "awards have")
                known.append("\(awards) unknown remaining units.")
            }
            if !read.unpricedSymbols.isEmpty {
                known.append(
                    "No usable price for \(read.unpricedSymbols.joined(separator: ", ")).")
            }
            if read.unsupportedCurrencyAwards > 0 {
                known.append("Some awards need currency conversion.")
            }
            details.append(known.joined(separator: " "))
        }
        let dates = [
            ("Oldest price", read.oldestPriceAsOf), ("Next scheduled vest", read.nextVestDate),
        ].compactMap { label, day in
            day.flatMap(LedgerDay.init).map { "\(label): \(values.day($0))" }
        }
        if !dates.isEmpty { details.append(dates.joined(separator: " · ")) }
        self.details = details
    }
}
