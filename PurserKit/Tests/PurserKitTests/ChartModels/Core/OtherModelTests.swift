import Foundation
import Testing

@testable import PurserKit

@Suite struct OtherModelTests {
    private let values = Sample.values

    private func edited(_ fixture: String, _ change: (inout [String: Any]) -> Void) throws -> Data {
        var json = try #require(
            try JSONSerialization.jsonObject(with: try Sample.json(fixture)) as? [String: Any])
        change(&json)
        return try JSONSerialization.data(withJSONObject: json)
    }

    @Test func netWorth() throws {
        let model = NetWorthModel(try Sample.read(try Sample.json("net-worth")), values: values)
        #expect(
            model.summary
                == "Net worth in the past year: $205,598.10 on Dec 26, 2025 to $241,245.59 on "
                + "Dec 26, 2026.")
        #expect(model.tiles.map(\.value) == ["$241,245.59", "$526,451.95", "-$285,206.36"])
        #expect(model.tiles[0].detail == "+$35,647.49 (+17.34%) in the past year")
        #expect(model.firstStep == model.steps.count - 1)
        #expect(model.ranges.count == 8 && model.range == "1y")
        let none = NetWorthModel(
            try Sample.read(edited("net-worth") { $0["history_start"] = NSNull() }), values: values)
        #expect(
            none.emptyReason
                == "No transactions yet: net worth history starts with the first one.")
        let short = NetWorthModel(
            try Sample.read(edited("net-worth") { $0["points"] = [Any]() }), values: values)
        #expect(short.emptyReason == "Not enough history yet to draw a trend.")
    }

    @Test func spendingStepsThroughEveryCategoryAndOpensIt() throws {
        let model = SpendingModel(try Sample.read(try Sample.json("spending")), values: values)
        #expect(
            model.steps.map(\.card.title) == [
                "Housing", "Travel", "Uncategorized", "Utilities", "Groceries", "Everything else",
            ])
        #expect(model.steps[0].opens == .category("expenses.housing"))
        #expect(model.steps[5].opens == nil)
        #expect(model.steps[0].card.rows.map(\.value) == ["$3,073.58", "48%", "3"])
        #expect(
            model.summary
                == "Spending, \(values.period(model.read.start, model.read.end)): $6,361.66. "
                + "Largest: Housing, $3,073.58.")
        #expect(model.tiles.map(\.value) == ["$10,007.28", "$6,361.66", "+$3,645.62"])
        #expect(model.tiles[2].detail == "36% of income")
        guard case .rows(let groups) = model.layout else { return #expect(Bool(false)) }
        #expect(groups.count == 1 && groups[0].rows.map(\.bar).first == .share(0.48))
        let empty = SpendingModel(
            try Sample.read(
                edited("spending") {
                    $0["bars"] = [Any]()
                    $0["everything_else"] = NSNull()
                }), values: values)
        #expect(empty.emptyReason == "No spending in this period.")
    }

    @Test func theBudgetSaysEachBarAndNamesEveryMark() throws {
        let model = BudgetModel(try Sample.read(try Sample.json("budget")), values: values)
        #expect(model.summary.hasPrefix("Budget against actual, "))
        #expect(model.summary.hasSuffix(": 5 lines, 3 over."))
        #expect(
            model.legend.map(\.label) == [
                "Budget", "Actual", "Scheduled to come", "Where spending would be at an even pace",
                "Over budget", "Where the budget ends, on a bar that runs past it",
            ])
        guard case .rows(let groups) = model.layout else { return #expect(Bool(false)) }
        #expect(groups.map(\.heading) == ["Spending", "Income", "Yearly lines, year to date"])
        let dining = groups[0].rows[0]
        #expect(dining.value == "$106 of $75" && dining.valueTone == .negative)
        #expect(
            dining.hint == "Dining: $105.62 spent of $75.00, $62.90 expected by today, over")
        #expect(groups[0].rows[2].hint.contains("$220.00 scheduled to come"))
        #expect(groups[1].rows[0].hint.contains("$4,800.00 received of $4,800.00"))
        #expect(model.steps.count == 5 && model.steps[0].opens == .category("expenses.dining"))
        #expect(model.steps[0].card.badge == "Over")
    }

    @Test func moreIncomeThanPlannedIsNeverOver() throws {
        let data = Data(
            String(decoding: try Sample.json("budget"), as: UTF8.self)
                .replacingOccurrences(of: "on_track", with: "above_plan").utf8)
        let model = BudgetModel(try Sample.read(data), values: values)
        #expect(model.steps[3].card.badge == "Above plan")
        guard case .rows(let groups) = model.layout else { return #expect(Bool(false)) }
        #expect(groups[1].rows[0].barTone == .accent)
        let empty = BudgetModel(
            try Sample.read(edited("budget") { $0["groups"] = [Any]() }), values: values)
        #expect(empty.emptyReason == "No lines for this period yet." && empty.legend.isEmpty)
    }

    @Test func requestsAskTheServersPaths() {
        let today = LedgerDay("2026-12-13")!
        var balance = ChartRequest.opening(account: "a1", type: "checking", isClosed: false)
        #expect(balance.request.target == "/accounts/a1/charts/balance?history=3m&forecast=30")
        balance.forecast = nil
        #expect(balance.request.target == "/accounts/a1/charts/balance?history=3m")
        balance = .balance(account: "a1", history: nil, forecast: 30)
        #expect(balance.request.target == "/accounts/a1/charts/balance?history=off&forecast=30")
        // One of the two is always asked for.
        balance.forecast = nil
        #expect(balance.history == "3m")
        #expect(
            ChartRequest.opening(account: "a", type: "brokerage", isClosed: false)
                == .balance(account: "a", history: "1y", forecast: nil))
        #expect(
            ChartRequest.opening(account: "a", type: "savings", isClosed: true).forecast == nil)
        #expect(
            ChartRequest.spendingThisMonth(today: today).request.target
                == "/charts/spending?start=2026-12-01&end=2026-12-13&limit=5")
        #expect(
            ChartRequest.spending(
                start: today.monthStart, end: today, previous: today.previousMonthToDate, limit: 200
            ).request.target
                == "/charts/spending?start=2026-12-01&end=2026-12-13&limit=200"
                + "&previous_start=2026-11-01&previous_end=2026-11-13")
        #expect(ChartRequest.netWorth(range: "5y").request.target == "/charts/net-worth?range=5y")
        #expect(ChartRequest.netWorth(range: nil).request.target == "/charts/net-worth")
        #expect(
            ChartRequest.budget(id: "active", period: "2026-12").request.target
                == "/budgets/active/charts/actual?period=2026-12")
    }

    @Test func words() throws {
        #expect(values.signedPercent(Money("18.72")!) == "+18.72%")
        #expect(values.signedPercent(Money("-4.90")!) == "-4.9%")
        #expect(values.signedPercent(Money("10.00")!) == "+10%")
        #expect(values.signedPercent(Money("0.00")!) == "0%")
        #expect([nil, 30, 365].map(values.forecastLength) == ["Off", "30d", "1Y"])
        #expect(
            [nil, 90, 365].map(values.forecastLengthInWords) == [
                "Off", "Next 90 days", "Next year",
            ])
        #expect(Values.offeredRanges(["all"]).isEmpty)
        let now = { (kind: String) throws in
            let alert: BalanceRead.Alert = try Sample.read(
                Data(#"{"kind":"\#(kind)","date":"2026-12-13","opening":true}"#.utf8))
            return values.alert(alert, limit: nil, currency: "USD")
        }
        #expect(try now("below_zero") == "Is below zero now.")
        #expect(try now("over_limit") == "Is over your limit now.")
        #expect(try now("something_new") == nil)
    }
}
