import Foundation
import Testing

@testable import PurserKit

/// A new budget from its form to the request.
@Suite struct NewBudgetFormTests {
    private let budgets: [Budget]
    private let suggestions: [String: BudgetSuggestions]

    init() throws {
        budgets = try Coding.decoder.decode(
            [Budget].self, from: SyntheticBackend.fixture("Budgets/budgets"))
        suggestions = try Coding.decoder.decode(
            [String: BudgetSuggestions].self, from: SyntheticBackend.fixture("Budgets/suggestions"))
    }

    private func form(copying source: String? = nil) throws -> NewBudgetForm {
        var form = NewBudgetForm(
            budgets: budgets, today: LedgerDay("2026-12-26")!, copying: source)
        for read in suggestions.values { form.take(read) }
        return form
    }

    @Test func aHistoryStartTicksEachCategoryUnderARootOnce() throws {
        let form = try form()
        let read = try #require(form.suggested)
        #expect(read.lookback == 12)
        for row in read.rows {
            let isTop = row.depth == 2 || (row.depth == 1 && !row.rollup)
            #expect(
                form[row.category].isIncluded == (isTop && row.suggested?.amount.isZero == false))
        }
        #expect(read.rows.first?.kind == .expense)
        #expect(read.rows.last?.kind == .income)
        #expect(form.suggestionWords.contains(" of \(read.rows.count) categories ticked."))
        #expect(!form.activates, "another budget is active")
    }

    @Test func changesAreKeptForEachNumberOfMonths() throws {
        var form = try form()
        let category = try #require(form.suggested?.rows.first?.category)
        form[category].amount = Money("12.34")
        form.lookback = 3
        #expect(form[category].amount != Money("12.34"))
        form.lookback = 12
        #expect(form[category].amount == Money("12.34"))
    }

    @Test func linesStartWithTheBudget() throws {
        var form = try form()
        form.name = "  Home  "
        form.month = LedgerDay("2027-03-15")!
        let rows = try #require(form.suggested?.rows)
        for row in rows { form[row.category].isIncluded = false }
        let (first, second) = (rows[0].category, rows[1].category)
        form[first] = .init(isIncluded: true, period: .monthly, amount: Money("10.00"))
        form[second] = .init(isIncluded: true, period: .yearly, amount: Money("90.00"))
        #expect(form.problem == nil)
        #expect(
            form.request.sent == [
                "name": "Home", "starts_on": "2027-03-01", "activate": false,
                "lines": [
                    [
                        "category": .string(first), "period": "monthly", "amount": "10.00",
                        "effective_from": "2027-03-01", "remove": false,
                    ],
                    [
                        "category": .string(second), "period": "yearly", "amount": "90.00",
                        "effective_from": "2027-01-01", "remove": false,
                    ],
                ],
            ])
    }

    @Test func aCopyStartsWhenItsSourceDoes() throws {
        let source = try #require(budgets.first { $0.name == "Next year" })
        var form = try form(copying: source.id)
        #expect(form.start == .copy)
        #expect(form.month.iso == "2027-01-01")
        form.name = "Copy"
        #expect(form.request.sent["copy_from"] == .string(source.id))
        #expect(form.request.sent["lines"] == nil)
        form.month = LedgerDay("2027-05-01")!
        #expect(form.month.iso == "2027-05-01")
        #expect(form.budgets.allSatisfy { !$0.isArchived })
    }

    @Test func whatIsMissing() throws {
        var form = try form()
        #expect(form.problem?.sentence == "Give the budget a name.")
        form.name = "Home"
        let category = try #require(
            form.suggested?.rows.first { form[$0.category].isIncluded }?.category)
        form[category].amount = nil
        #expect(form.problem?.sentence == "Every ticked category needs an amount.")
        form[category].isIncluded = false
        #expect(form.problem == nil)
        form.start = .copy
        form.copyFrom = nil
        #expect(form.problem?.sentence == "Choose the budget to copy.")
    }
}
