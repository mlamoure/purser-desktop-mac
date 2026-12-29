import Foundation

@testable import PurserKit

/// Made-up answers in the server's shape, for the tests of Budgets.
enum BudgetsSamples {
    static let values = Values(locale: Locale(identifier: "en_US"), timeZone: .gmt)
    static let names = PathNames(
        [
            ("expenses.dining", "Dining"), ("expenses.dining.coffee", "Coffee"),
            ("expenses.home", "Home"), ("expenses.home.repairs", "Repairs"),
            ("expenses.home.utilities", "Utilities"),
        ].map { (path: $0.0, name: $0.1) })

    static func day(_ iso: String) -> LedgerDay { LedgerDay(iso)! }
    static func money(_ text: String) -> Money { Money(text)! }

    /// March 2025 of a budget that starts in February, looked at in December 2026.
    static func view(
        _ mode: BudgetView.Mode = .month, month: String = "2025-03-01",
        today: String = "2026-12-12", starts: String = "2025-02-01",
        from: BudgetView.ApplyFrom = .period
    ) -> BudgetView {
        BudgetView(
            mode: mode, month: day(month), today: day(today), startsOn: day(starts), applyFrom: from
        )
    }

    typealias Version = (from: String, period: BudgetPeriod, amount: String?)

    /// A line whose version of `now` counts today, by default the last one.
    static func target(
        _ versions: [Version], now: String? = nil, months: [Money?]? = nil, ended: Bool = false
    ) -> BudgetTarget {
        let made = versions.map {
            BudgetVersion(
                effectiveFrom: day($0.from), period: $0.period, amount: $0.amount.map(money),
                monthAmounts: $0.period == .monthly ? months : nil)
        }
        let current = made.first { $0.effectiveFrom.iso == now } ?? made.last!
        return BudgetTarget(category: "expenses.food", ended: ended, now: current, versions: made)
    }

    static func line(
        _ category: String, _ fields: [String: JSONValue] = [:]
    ) -> BudgetStatusLine {
        let line: [String: JSONValue] = [
            "category": .string(category), "kind": "expense", "period": "monthly", "parent": nil,
            "budget": "100.00", "actual": "40.00", "left": "60.00", "state": "under",
        ]
        return decode(.object(line.merging(fields) { $1 }))
    }

    static func decode<T: Decodable>(_ value: JSONValue) -> T {
        try! Coding.decoder.decode(T.self, from: Coding.encoder.encode(value))
    }
}
