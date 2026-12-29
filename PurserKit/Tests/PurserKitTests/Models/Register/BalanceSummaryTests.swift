import Testing

@testable import PurserKit

@Suite struct BalanceSummaryTests {
    private func summary(
        _ type: String = "checking", comparison: JSONValue? = nil,
        snapshot: [String: JSONValue] = [:], _ changes: [String: JSONValue] = [:]
    ) throws -> BalanceSummary {
        let base: JSONValue = [
            "status": "ok", "balance": "1000.0000", "balance_date": "2026-12-12",
            "freshness": "fresh", "comparison": comparison ?? nil,
        ]
        let account = try sampleAccount(
            type, ["bank_snapshot": base.with(snapshot)].merging(changes) { $1 })
        return BalanceSummary(account, values: sampleValues, today: LedgerDay("2026-12-13"))
    }

    @Test func theTwoBalancesAreCompared() throws {
        let waiting = try summary(
            comparison: sampleFigures(difference: "-50", notCleared: 2, total: "-50"))
        #expect(waiting.balance == "$950.00" && waiting.online?.balance == "$1,000.00")
        #expect(waiting.verdict == .notCleared("2 not cleared · -$50.00"))
        #expect(waiting.difference == nil && waiting.online?.asOf == "as of Dec 12")
        #expect(
            waiting.lines.map(\.label) == ["Cleared", "Not cleared · 2", "Purser balance"])
        #expect(try summary(comparison: sampleFigures(difference: "0")).verdict == .same)
        #expect(
            try summary(comparison: sampleFigures(difference: "12", unexplained: "12")).verdict
                == .difference("Difference $12.00"))
    }

    /// The server keeps four places: a part of a cent is a difference too.
    @Test func lessThanACentIsNotNothing() throws {
        let small = try summary(
            comparison: sampleFigures(difference: "-0.0040", unexplained: "-0.0040"))
        #expect(small.verdict == .difference("Difference -$0.0040"))
        let waiting = try summary(
            comparison: sampleFigures(
                difference: "0.0060", notCleared: 1, total: "-0.0040", unexplained: "0.0100"))
        #expect(waiting.verdict == .notCleared("1 not cleared · -$0.0040"))
        #expect(waiting.difference == "Difference +$0.01")
        #expect(waiting.lines[1].value == "-$0.0040")
        let card = try summary(
            "credit_card", ["credit_limit": "1000", "today_balance": "-1000.004"])
        #expect(card.credit == "$0.0040 over your limit")
    }

    @Test func partsThatPullApartShowTheirSigns() throws {
        let both = try summary(
            comparison: sampleFigures(
                difference: "12", notCleared: 1, total: "-50", unexplained: "62"))
        #expect(both.verdict == .notCleared("1 not cleared · -$50.00"))
        #expect(both.difference == "Difference +$12.00")
        // They cancel out, but something is still waiting: no verdict.
        let cancelled = try summary(
            comparison: sampleFigures(
                difference: "0", notCleared: 1, total: "-50", unexplained: "50"))
        #expect(cancelled.verdict == nil && cancelled.difference == nil)
    }

    @Test func anOldBalanceIsNotCompared() throws {
        let stale = try summary(
            comparison: sampleFigures(difference: "12", unexplained: "12"),
            snapshot: ["freshness": "stale", "age_days": 3])
        #expect(stale.verdict == .notCompared)
        #expect(stale.online?.asOf == "as of Dec 12, 3 days ago" && stale.online?.isStale == true)
    }

    @Test func aBankWithoutABalance() throws {
        let none = try summary(snapshot: [
            "balance": nil, "comparison_unavailable": "no_bank_balance",
            "register_balance": sampleFigures(difference: nil),
        ])
        #expect(none.online == nil && none.verdict == nil)
        #expect(none.unavailable == "The bank sent no balance to compare")
        let unpriced = try summary(
            "brokerage", snapshot: ["comparison_unavailable": "unpriced_holdings"])
        #expect(unpriced.unavailable == "No comparison available")
    }

    @Test func aBrokerageUsesTheBanksValues() throws {
        let summary = try summary(
            "brokerage",
            comparison: sampleFigures(
                difference: "-50", unexplained: "-50",
                ["cash_balance": "150", "holdings_value": "800"]),
            ["today_balance": "1100"])
        #expect(summary.label == "Purser balance at the bank's values")
        #expect(summary.balance == "$950.00")
        #expect(summary.detail == "cash $150.00 + holdings $800.00")
        #expect(summary.lines.suffix(2).map(\.value) == ["$150.00", "$800.00"])
    }

    @Test func aCardSaysItsCredit() throws {
        let card: [String: JSONValue] = ["credit_limit": "1000", "today_balance": "-200"]
        let left = try summary("credit_card", card)
        #expect(left.credit == "Credit remaining $800.00 of $1,000" && !left.isOverLimit)
        let over = try summary("credit_card", card.merging(["today_balance": "-1200"]) { $1 })
        #expect(over.credit == "$200.00 over your limit" && over.isOverLimit)
        let available = try summary(
            "credit_card", snapshot: ["balance": nil, "available_balance": "750"], card)
        #expect(available.online?.balance == nil)
        #expect(available.online?.lines.last?.label == "Available credit (from the bank)")
        #expect(available.online?.lines.last?.value == "$750.00")
    }

    @Test func withoutAFeedNothingIsCompared() throws {
        let account = try sampleAccount(
            "cash",
            [
                "feed_provider": nil,
                "bank_snapshot": [
                    "status": "not_connected", "comparison_unavailable": "not_connected",
                    "register_balance": sampleFigures(
                        difference: nil, notCleared: 1, total: "-5"),
                ],
            ])
        #expect(!account.hasFeed && !account.comparesBalances)
        let summary = BalanceSummary(account, values: sampleValues, today: nil)
        #expect(summary.verdict == nil && summary.online == nil && summary.unavailable == nil)
        #expect(summary.lines.isEmpty)
        #expect(account.notClearedNote == "In Purser and not marked cleared yet.")
        let total = account.notClearedTotal(isNarrowed: false, values: sampleValues)
        #expect(total?.words == "1 transaction" && total?.total == "-$5.00")
        #expect(
            account.notClearedTotal(isNarrowed: true, values: sampleValues)?.words
                == "1 transaction on this account")
    }

    @Test func theNoteTellsPendingFromUnseen() throws {
        func note(_ changes: [String: JSONValue]) throws -> String? {
            try sampleAccount(
                "checking",
                [
                    "bank_snapshot": [
                        "status": "ok",
                        "comparison": sampleFigures(
                            difference: "0", notCleared: 3, total: "-5", changes),
                    ]
                ]
            ).notClearedNote
        }
        #expect(try note([:])?.contains("not yet seen by the online sync") == true)
        #expect(try note(["uncleared_count": 1])?.contains("still to clear") == true)
    }

    @Test func theFactsSayOnlyWhatIsSet() throws {
        let now = LedgerDay("2026-12-18")!.start
        func facts(_ type: String, _ changes: [String: JSONValue] = [:]) throws -> [String] {
            try sampleAccount(type, changes).facts(
                values: sampleValues, lastSync: .last(now.addingTimeInterval(-300)), now: now)
        }
        #expect(try facts("checking") == ["Checking", "SimpleFIN, synced 5 minutes ago"])
        #expect(
            try facts("checking", ["feed_provider": nil, "min_balance": "500"])
                == ["Checking", "Entered by hand", "Minimum balance $500.00"])
        #expect(
            try facts("credit_card", ["feed_provider": nil, "statement_close_day": 21])
                == ["Credit card", "Entered by hand", "Statement closes day 21"])
        #expect(
            try facts(
                "brokerage",
                [
                    "feed_provider": nil, "holdings_source": "manual",
                    "investment_kind": "roth_ira", "tax_treatment": "tax_free",
                    "closed_at": "2026-12-01T00:00:00Z",
                ])
                == [
                    "Roth IRA", "Tax-free", "Closed", "Entered by hand",
                    "Holdings entered in Purser",
                ])
    }
}
