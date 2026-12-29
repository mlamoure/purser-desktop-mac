import Foundation
import Testing

@testable import PurserKit

/// The Linux client's tests of `where_it_went.rs`, by name, and the month chart's.
@Suite struct SpendingRowsTests {
    private let values = Sample.values
    private var rows: SpendingRows { SpendingRows(values: values, previousName: "November") }

    private func read<T: Decodable>(_ json: String) throws -> T {
        try Coding.decoder.decode(T.self, from: Data(json.utf8))
    }

    private func chart(_ bars: String) throws -> SpendingRead {
        try read(
            """
            {"start":"2026-12-01","end":"2026-12-24","total":"3334.93","bars":[\(bars)],
             "tiles":{"spending":"3334.93","income":"3000.00","left_over":"-334.93",
              "left_over_pct":-11,"previous":{"spending_change":"51.19","income_change":"0.00",
              "left_over_change":"-51.19"}},
             "balance_adjustments":{"total":"4.17","transaction_count":1}}
            """)
    }

    private let bars = """
        {"key":"expenses.housing","name":"Housing","has_children":true,"total":"3073.58",
         "share_pct":58,"transaction_count":3,"previous":"2626.09","change":"447.49"},
        {"key":"expenses.groceries","name":"Groceries","has_children":false,"total":"251.35",
         "share_pct":0,"transaction_count":4,"previous":"251.35","change":"0.00"},
        {"key":"expenses.gifts","name":"Gifts","total":"10.00","share_pct":null,
         "transaction_count":1}
        """

    private func groups(_ groups: String, more: String = "") throws -> SpendingSummary {
        try read(
            """
            {"groups":[\(groups)],"grand_total":"200.00","group_count":4,"truncated":true\(more)}
            """)
    }

    @Test func categoriesOpenInPlaceWithTheirOwnRow() throws {
        let read = try chart(bars)
        let loading = rows.categories(read) { _ in .loading }
        #expect(loading.map(\.name) == ["Housing", "Groceries", "Gifts", "Total"])
        #expect(loading[0].share?.label == "58%" && loading[0].share?.width == 58)
        #expect(loading[0].change == "$447.49 more than November")
        #expect(loading[1].share?.label == "<1%")
        #expect(loading[1].change == "the same as November")
        #expect(loading[2].share == nil && loading[2].change == nil)
        #expect(loading[1].children == nil)
        #expect(loading[3].kind == .total && loading[3].amount == Money("3334.93"))
        #expect(
            loading[0].spoken(values) == "Housing, 58%, $447.49 more than November, $3,073.58")
        #expect(loading[0].children?.map(\.kind) == [.note])
        #expect(loading[0].children?.first?.name == "Loading Housing sub-categories…")

        let under = try groups(
            """
            {"key":"expenses.housing","name":"Housing","total":"2300.00","has_children":false},
            {"key":"expenses.housing.interest","name":"Mortgage interest","total":"773.58",
             "has_children":true}
            """)
        let open = rows.categories(read) { path in
            path == "expenses.housing" ? .read(under.groups) : .read([])
        }
        let lines = try #require(open[0].children)
        #expect(lines.map(\.name) == ["Housing (not in a sub-category)", "Mortgage interest"])
        #expect(lines[0].kind == .own && lines[0].id == "expenses.housing#own")
        #expect(lines[1].kind == .category("expenses.housing.interest"))
        #expect(lines[1].spoken(values) == "Mortgage interest, $773.58")
        #expect(
            lines[1].children?.map(\.name) == ["Nothing in Mortgage interest in this period."])
        let failed = rows.categories(read) { _ in .failed("No answer.") }
        #expect(
            failed[0].children?.first?.name
                == "Could not load Housing sub-categories: No answer.")
    }

    @Test func noBarsSayWhy() throws {
        #expect(rows.categories(try chart("")) { _ in .loading }.isEmpty)
        #expect(SpendingRows.nothing == "No spending in this period.")
    }

    @Test func payeesWithSharesChangesAndWhatWasLeftOut() throws {
        let read = try groups(
            """
            {"key":"Corner Grocer","name":"Corner Grocer","total":"150.00","has_children":false},
            {"key":"(none)","name":"(none)","total":"50.00","has_children":false}
            """)
        let before: SpendingSummary = try self.read(
            """
            {"groups":[{"key":"Corner Grocer","name":"Corner Grocer","total":"170.00",
             "has_children":false}],"grand_total":"170.00","group_count":1,"truncated":false}
            """)
        let payees = rows.payees(read, before: before)
        #expect(payees.map(\.name) == ["Corner Grocer", "No payee", "Total"])
        #expect(payees[0].share?.label == "75%")
        #expect(payees[0].change == "$20.00 less than November")
        #expect(payees[0].kind == .payee("Corner Grocer"))
        #expect(payees[1].change == "$50.00 more than November")
        #expect(payees[1].kind == .payee(nil))
        #expect(payees[2].amount == Money("200.00"))
        #expect(
            SpendingRows.leftOut(read, values)
                == "The 2 largest payees are shown; 2 more are in the total.")
        // A cut-short earlier list leaves an unlisted payee's change unknown.
        let cut: SpendingSummary = try self.read(
            #"{"groups":[],"grand_total":"0","group_count":300,"truncated":true}"#)
        #expect(rows.payees(read, before: cut)[0].change == nil)
        #expect(rows.payees(read, before: nil)[0].change == nil)
    }

    @Test func aPayeesShareIsTheWebs() {
        func percent(_ part: String, _ whole: String) -> Int? {
            Money(part)!.percent(of: Money(whole)!)
        }
        #expect(percent("1", "3") == 33 && percent("2", "3") == 67)
        // A half goes up.
        #expect(percent("0.5", "100") == 1 && percent("0.4999", "100") == 0)
        #expect(percent("12.5000", "100.0000") == 13)
        #expect(percent("150", "100") == 150)
        #expect(percent("-5", "100") == 0)
        #expect(percent("5", "0") == nil && percent("5", "-10") == nil)
        #expect(Money("0.1")!.minus(Money("0.3")!) == Money("-0.2"))
    }

    @Test func aSearchKeepsTheRowsWithItsWordsAndWhatTheyAreUnder() throws {
        let under = try groups(
            """
            {"key":"expenses.housing.interest","name":"Mortgage interest","total":"773.58",
             "has_children":false}
            """)
        let all = rows.categories(try chart(bars)) { _ in .read(under.groups) }
        func names(_ text: String) -> [String] {
            SpendingRows.matching(text, in: all).map(\.name)
        }
        #expect(names(" ") == all.map(\.name))
        #expect(names("GROC") == ["Groceries"])
        #expect(names("mortgage") == ["Housing"])
        #expect(names("total").isEmpty)
    }

    @Test func theFiguresSayTheirChangeAndTheShareOfIncome() throws {
        let read = try chart(bars)
        let tiles = SpendingFigures.tiles(read, previousName: "November", values: values)
        #expect(tiles.map(\.label) == ["Income", "Spending", "Left over"])
        #expect(tiles.map(\.value) == ["$3,000.00", "$3,334.93", "-$334.93"])
        #expect(tiles[0].detail == "the same as November")
        #expect(tiles[1].detail == "$51.19 more than November")
        #expect(tiles[2].detail == "-11% of income · $51.19 less than November")
        #expect(tiles[2].tone == .negative)
        #expect(
            SpendingFigures.adjustments(read, values: values)
                == "Balance adjustments, not counted as spending: $4.17 (1 transaction)")
    }

    // MARK: Month by month

    private func months(
        _ groups: String, _ range: SpendingRange, category: String? = nil
    ) throws -> SpendingMonths {
        SpendingMonths(
            try read(
                #"{"groups":[\#(groups)],"grand_total":"0","group_count":0,"truncated":false}"#),
            months: range.chartMonths, category: category, range: range, values: values)
    }

    private let november =
        #"{"key":"2026-11","name":"2026-11","total":"5318.07","has_children":false}"#

    @Test func eachMonthIsABarThatReadsItsMonthAndAmount() throws {
        let range = SpendingPeriod.thisQuarter.range(today: LedgerDay("2026-11-17")!)
        let chart = try months(november, range)
        #expect(chart.steps.count == 12 && chart.emptyReason == nil)
        let last = try #require(chart.steps.last)
        #expect(last.card.spoken == "November 2026. Spending, $5,318.07")
        #expect(last.opens == .day(LedgerDay("2026-11-01")!))
        // A month the server does not list had no spending.
        #expect(chart.steps[0].value.isZero)
        #expect(
            chart.steps.map(\.axisLabel).prefix(3) == ["Dec 2025", "Jan 2026", "Feb"])
        #expect(
            chart.summary
                == "Spending by month, December 2025 to November 2026. "
                + "The period is October 1 to November 17, 2026.")
        // The period's own months are the accented ones.
        #expect(chart.series.map(\.tone) == [.faint, .accent])
        #expect(chart.series[1].points.map(\.place) == [.bar(10), .bar(11)])
    }

    @Test func manyMonthsNameOnlyTheirYears() throws {
        let range = SpendingRange(
            start: LedgerDay("2024-06-01")!, end: LedgerDay("2026-11-17")!, months: nil)
        let labels = try months(november, range).steps.compactMap(\.axisLabel)
        #expect(labels.count == 30 && labels.filter { !$0.isEmpty } == ["2025", "2026"])
    }

    @Test func withoutSpendingTheChartSaysSo() throws {
        let range = SpendingPeriod.thisMonth.range(today: LedgerDay("2026-11-17")!)
        #expect(try months("", range).emptyReason == "No spending in these months.")
        #expect(
            try months("", range, category: "Travel").emptyReason
                == "No Travel spending in these months.")
        // Only money back is no spending either.
        let refund = november.replacingOccurrences(of: "5318.07", with: "-20.00")
        #expect(try months(refund, range).emptyReason != nil)
    }
}
