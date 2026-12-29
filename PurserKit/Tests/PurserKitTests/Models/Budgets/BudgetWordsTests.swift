import Foundation
import Testing

@testable import PurserKit

/// The web's words for the server's figures, and the order of the rows.
@Suite struct BudgetWordsTests {
    private typealias Samples = BudgetsSamples
    private let values = Samples.values
    private let names = Samples.names

    @Test func statesAndVariances() {
        #expect(BudgetWords.state("over", .expense)?.words == "Over")
        #expect(BudgetWords.state("over", .income) == nil)
        #expect(BudgetWords.state("projected_over", .expense)?.words == "Projected over")
        #expect(BudgetWords.state("above_plan", .income)?.words == "Above plan")
        #expect(BudgetWords.state("under", .expense) == nil)

        func yearToDate(_ variance: String, _ kind: String = "expense") -> (String, Bool)? {
            Samples.line(
                "expenses.dining",
                ["kind": .string(kind), "ytd": ["variance": .string(variance)]]
            ).yearToDateWords(values).map { ($0.words, $0.isOver) }
        }
        #expect(yearToDate("-30.62")! == ("$30.62 over", true))
        #expect(yearToDate("0.00")! == ("On budget", false))
        #expect(yearToDate("-5.00", "income")! == ("$5.00 above plan", false))
        #expect(Samples.line("expenses.dining").yearToDateWords(values) == nil)
        #expect(BudgetWords.variance(Samples.money("12.00"), .income) == "below plan")
    }

    @Test func theBasisOfASuggestion() {
        #expect(BudgetWords.basis("annualized_from_6_months") == "6 months, as a year")
        #expect(BudgetWords.basis("annualized_from_1_months") == "1 month, as a year")
        #expect(BudgetWords.basis("median_month") == "a typical month")
        #expect(BudgetWords.basis("scheduled_monthly_equivalent") == "scheduled bills")
        #expect(BudgetWords.basis("trailing_12_months") == "the last 12 months")
        #expect(BudgetWords.basis("something_new") == "something new")
    }

    @Test func notesSayWhatALineCounts() {
        func notes(_ fields: [String: JSONValue]) -> [String] {
            Samples.line("expenses.dining.coffee", fields).notes(
                start: Samples.day("2026-01-01"), end: Samples.day("2026-12-31"), names: names,
                values: values)
        }
        #expect(
            notes(["covered_from": "2026-03-01", "carved_from": "expenses.dining"]) == [
                "Judged on its own, apart from Dining", "Counts from March 2026 only",
            ])
        #expect(
            notes(["covered_from": "2026-01-01", "covered_to": "2026-05-31"]) == [
                "Counts to May 2026 only"
            ])
        #expect(
            notes(["covered_from": "2026-01-01", "covered_to": "2026-12-31"]).isEmpty)
        #expect(
            notes(["carved_out": ["expenses.home.repairs", "expenses.home.utilities"]]) == [
                "Leaves out Repairs, Utilities"
            ])
    }

    @Test func aRefusalNamesTheCategory() {
        #expect(
            BudgetWords.refusal(
                "line 1 (expenses.dining.coffee): amount must be zero or more", names: names)
                == "Coffee: amount must be zero or more")
        #expect(BudgetWords.refusal("Something else", names: names) == "Something else")
    }

    @Test func rowsFollowTheCategoryTree() throws {
        let status = try Self.recorded("status", "e7bc8ca7-a1a9-470b-bc9a-6cc482d8d760/2026-12")
        let rows = BudgetRows(names: names, values: values, targets: [:]).tree(
            [
                Samples.line("expenses.dining.coffee", ["parent": "expenses.dining"]),
                Samples.line(
                    "expenses.dining",
                    [
                        "everything_else": [
                            "budget": "65.00", "actual": "1.00", "variance": "64.00",
                        ]
                    ]),
                Samples.line("expenses.home.utilities"), Samples.line("expenses.home.repairs"),
            ], in: "spending", status, .month)
        #expect(rows.map(\.name) == ["Dining", "Home"])
        #expect(rows[0].children?.map(\.name) == ["Coffee", "Everything else in Dining"])
        #expect(rows[0].children?.last?.left == Samples.money("64.00"))
        #expect(rows[1].kind == .heading)
        #expect(rows[1].children?.map(\.name) == ["Repairs", "Utilities"])
        #expect(rows[0].children?.first?.parent == "Dining")
    }

    @Test func aRowIsReadAsCategoryStateBudgetActualAndLeft() throws {
        let status = try Self.recorded("status", "e7bc8ca7-a1a9-470b-bc9a-6cc482d8d760/2026-12")
        let line = Samples.line(
            "expenses.dining",
            ["actual": "130.00", "left": "-30.00", "state": "over", "ytd": ["variance": "-30.00"]])
        let row = try #require(
            BudgetRows(names: names, values: values, targets: [:]).tree(
                [line], in: "spending", status, .month
            ).first)
        #expect(
            row.spoken(values) == "Dining, Over, budget $100.00, actual $130.00, "
                + "left minus $30.00, Monthly, year to date $30.00 over")
        #expect(row.leftIsOver)
    }

    @Test func theChoiceOfWhereChangesStart() {
        let now = Samples.view(month: "2026-12-01")
        #expect(now.applyLabel(values) == "this month")
        #expect(
            now.applyWords(values)
                == "Edits count from December 2026 (a yearly line from 2026); earlier months keep "
                + "their budget.")
        #expect(Samples.view().applyLabel(values) == "March 2025")
        #expect(
            Samples.view().applyWords(values)
                == "Edits count from March 2025 (a yearly line from 2025), and amounts show what "
                + "was in effect then; earlier months keep their budget.")
        #expect(Samples.view().startLabel(values) == "the budget's start (February 2025)")
        #expect(
            Samples.view(from: .start).applyWords(values)
                == "Edits rewrite the budget for every month since it started.")
        #expect(Samples.view(from: .start).applyLabel(values) == "March 2025")
    }

    @Test func theFiguresAndNoticesOfARecordedMonth() throws {
        let status = try Self.recorded("status", "e7bc8ca7-a1a9-470b-bc9a-6cc482d8d760/2026-12")
        let figures = status.figures(
            Samples.view(month: "2026-12-01", starts: "2026-10-01"), values)
        #expect(
            figures.map(\.label) == ["Spent", "Income", "Scheduled bills to come", "Over budget"])
        #expect(figures[0].hint.hasPrefix("of $2,320.00"))
        #expect(figures[2].hint == "from scheduled transactions, this month")
        #expect(figures[3].isNegative)
        #expect(figures[3].amount?.isNegative == false)
        #expect(figures[3].hint == "budget less spent and bills to come")
        #expect(status.adjustmentWords(values)?.hasSuffix("(1 transaction)") == true)

        // What the server did not say is not zero.
        let unsaid = try Self.recorded(
            "status", "e7bc8ca7-a1a9-470b-bc9a-6cc482d8d760/2026-12"
        ) {
            $0.with([
                "totals": $0["totals"]!.with([
                    "expense": $0["totals"]!["expense"]!.with(["scheduled_remaining": nil])
                ])
            ])
        }
        let bills = unsaid.figures(
            Samples.view(month: "2026-12-01", starts: "2026-10-01"), values)[2]
        #expect(bills.label == "Scheduled bills to come" && bills.amount == nil)

        let old = try Self.recorded("status", "00000000-0000-4000-8000-00000000b003/2026-12")
        #expect(
            old.figures(Samples.view(month: "2026-12-01"), values).last?.hint
                == "$5.73 a day for 5 days")

        let ahead = try Self.recorded("status", "00000000-0000-4000-8000-00000000b002/2027-01")
        let food = PathNames([(path: "expenses.food", name: "Food")])
        #expect(
            ahead.warningWords(names: food, values: values) == [
                "The lines under Food add up to $470.00, more than its $400.00."
            ])
    }

    @Test func budgetsInWords() {
        let budget: Budget = Samples.decode([
            "id": "b", "name": "Home", "notes": nil, "starts_on": "2026-01-01", "is_active": true,
            "archived_at": nil,
        ])
        #expect(BudgetWords.choice(budget) == "Home (active)")
        #expect(
            BudgetWords.archive(budget).detail
                == "It leaves the list; you can restore it later. No budget will be active until "
                + "you make another one active.")
    }

    static func recorded(_ name: String, _ key: String, change: (JSONValue) -> JSONValue = { $0 })
        throws -> BudgetStatus
    {
        let all = try Coding.decoder.decode(
            JSONValue.self, from: SyntheticBackend.fixture("Budgets/\(name)"))
        return BudgetsSamples.decode(change(try #require(all[key])))
    }
}
