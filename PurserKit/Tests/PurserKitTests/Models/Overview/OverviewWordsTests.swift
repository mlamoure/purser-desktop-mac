import Foundation
import PurserAPI
import Testing

@testable import PurserKit

@Suite struct OverviewWordsTests {
    @Test func theDayIsLongWithItsWeekday() throws {
        let day = try #require(LedgerDay("2026-11-29"))
        #expect(american.weekdayDate(day) == "Sunday, November 29, 2026")
        #expect(american.weekdayDate(day.adding(days: 15)) == "Monday, December 14, 2026")
        let german = Values(locale: Locale(identifier: "de_DE"), timeZone: .gmt)
        #expect(german.weekdayDate(day) == "Sonntag, 29. November 2026")
    }

    private func budget(_ variance: String) throws -> BudgetLine? {
        let base = try #require(try recorded("Overview/budget-status")["totals"]?["expense"])
        return BudgetLine(
            try answer(
                base,
                ["actual": "820.00", "budget": "1200.00", "variance": .string(variance)]),
            values: american)
    }

    @Test func theBudgetSaysWhatIsLeftOrOver() throws {
        let left = try #require(try budget("380.00"))
        #expect(left.text == "Budget: $820.00 of $1,200.00, $380.00 left" && !left.isOver)
        let over = try #require(try budget("-40.5"))
        #expect(over.text == "Budget: $820.00 of $1,200.00, $40.50 over" && over.isOver)
        #expect(over.rest == "$40.50 over")
    }

    private let checking = AccountSummary(
        id: "c", name: "Everyday Checking", type: "checking", balance: nil)

    private func forecast(low: String, alerts: [JSONValue]) throws -> ForecastLine? {
        let base = try recorded("balance")
        let tiles = try #require(base["tiles"])
        let read: BalanceRead = try answer(
            base,
            [
                "alerts": .array(alerts),
                "tiles": tiles.with([
                    "lowest": ["date": "2026-12-18", "value": .string(low), "forecast": true]
                ]),
            ])
        return ForecastLine(checking, read, days: 30, values: american)
    }

    private func alert(
        _ kind: String, _ day: String, _ threshold: String = "0", opening: Bool = false
    ) -> JSONValue {
        [
            "kind": .string(kind), "date": .string(day), "threshold": .string(threshold),
            "opening": .bool(opening),
        ]
    }

    @Test func aForecastSaysHowLowItStays() throws {
        let line = try #require(try forecast(low: "4104.4200", alerts: []))
        #expect(line.text == "Everyday Checking stays above $4,104.42 for the next 30 days.")
        #expect(!line.isWarning)
    }

    @Test func aForecastNamesWhatItFallsBelow() throws {
        let minimum = try #require(
            try forecast(
                low: "1819.1600", alerts: [alert("below_minimum", "2026-12-18", "2000.0000")]))
        #expect(
            minimum.text
                == "Everyday Checking falls below its minimum balance of $2,000.00 on Dec 18, 2026,"
                + " lowest $1,819.16 on Dec 18, 2026.")
        #expect(minimum.isWarning)
        // Both on one day: the minimum first, whatever the order they came in.
        let both = try #require(
            try forecast(
                low: "-20",
                alerts: [
                    alert("below_zero", "2026-12-18"),
                    alert("below_minimum", "2026-12-18", "250"),
                    alert("over_limit", "2026-12-18"),
                ]))
        #expect(
            both.text
                == "Everyday Checking falls below its minimum balance of $250.00 on Dec 18, 2026"
                + " and below zero on Dec 18, 2026, lowest -$20.00 on Dec 18, 2026.")
        let now = try #require(
            try forecast(
                low: "-60",
                alerts: [
                    alert("below_minimum", "2026-12-20", "250"),
                    alert("below_zero", "2026-12-13", opening: true),
                ]))
        #expect(
            now.text
                == "Everyday Checking is below zero now and falls below its minimum balance of "
                + "$250.00 on Dec 20, 2026, lowest -$60.00 on Dec 18, 2026.")
    }

    private func unvested(_ changes: [String: JSONValue]) throws -> UnvestedStock? {
        UnvestedStock(
            try answer(try recorded("Overview/potential"), changes), values: american)
    }

    @Test func unvestedStockIsNothingWithoutAwards() throws {
        #expect(try unvested(["complete": true, "unvested_awards": 0]) == nil)
        let whole = try #require(try unvested([:]))
        #expect(whole.netWorth == Money("250974.59") && whole.assets == Money("536180.95"))
        #expect(whole.summary == "Unvested stock: $9,729.00" && whole.warnings.isEmpty)
        #expect(
            whole.details.last == "Oldest price: Dec 26, 2026 · Next scheduled vest: Mar 15, 2027")
    }

    @Test func anIncompleteValuationSaysWhatIsMissing() throws {
        let stock = try #require(
            try unvested([
                "complete": false, "unvested_awards": 2, "potential_net_worth": "150000.00",
                "unvested_value": "12000", "known_unvested_value": "9000",
                "unknown_quantity_awards": 1, "unpriced_symbols": ["INIT"],
                "unsupported_currency_awards": 1, "stale_price_symbols": ["ACME"],
                "oldest_price_as_of": nil, "next_vest_date": nil,
            ]))
        #expect(stock.netWorth == Money("150000"))
        #expect(stock.warnings == ["Valuation incomplete", "Stale prices: ACME."])
        #expect(stock.summary == "Unvested stock: $12,000.00")
        #expect(
            stock.details.last
                == "Known priced awards: $9,000.00. 1 award has unknown remaining units. "
                + "No usable price for INIT. Some awards need currency conversion.")
        #expect(stock.details.count == 2)
    }
}
