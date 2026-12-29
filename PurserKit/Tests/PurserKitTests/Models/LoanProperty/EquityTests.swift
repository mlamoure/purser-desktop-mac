import Foundation
import Testing

@testable import PurserKit

/// `EquityCard.test.tsx`, on its own report and on the recorded one.
@MainActor @Suite struct EquityTests {
    private let values = LoanSamples.values

    private static let report: JSONValue = [
        "account_id": "home", "currency": "USD", "as_of": "2026-12-12", "value": "585000.0000",
        "owed": "421744.7200", "equity": "163255.2800", "owned_percent": "28",
        "loan_to_value_percent": "72",
        "breakdown": [
            "first_common_on": "2023-03-24", "down_payment": "50000.0000",
            "principal_paid_down": "28255.2800", "change_in_value": "85000.0000",
            "improvements": "0.0000",
        ],
        "principal_paid_this_year": "10052.2100", "has_linked_loans": true,
        "loans": [["account_id": "loan", "currency": "USD", "owed": "421744.7200"]],
        "series": [
            ["date": "2023-03-24", "value": "500000.0000", "owed": "450000.0000"],
            ["date": "2026-12-12", "value": "585000.0000", "owed": "421744.7200"],
            ["date": "2047-01-01", "value": "585000.0000", "owed": "0"],
        ],
        "follows_schedule": true, "holds_owed": false,
    ]

    private func equity(_ more: [String: JSONValue] = [:]) throws -> Equity {
        try Self.report.with(more).decode(Equity.self)
    }

    @Test func whatIsOwnedAndWhatItIsBuiltFrom() throws {
        let equity = try equity()
        #expect(equity.valueWords(values) == "Value $585,000.00")
        let loans = equity.loanWords(values) { $0 == "loan" ? "Mortgage" : nil }
        #expect(loans.map { "\($0.lead) \($0.name) \($0.owed)" } == ["less Mortgage $421,744.72"])
        #expect(equity.loanWords(values) { _ in nil }.first?.name == "Secured loan")
        #expect(equity.equityWords(values) == "$163,255.28")
        #expect(equity.shareWords(values) == "You own 28% · loan to value 72%")
        #expect(
            equity.builtFrom(values).map { "\($0.label): \($0.amount)" } == [
                "Down payment: $50,000.00", "Principal paid down: $28,255.28",
                "Change in value: +$85,000.00", "Improvements (money put in): $0.00",
                "Equity today: $163,255.28",
            ])
        #expect(
            equity.principalWords(values) == "In 2026 you paid down $10,052.21 of principal.")
        #expect(
            equity.futureNote(values)
                == "Lighter after today: your schedule, value held at $585,000")
    }

    @Test func moreOwedThanItIsWorth() throws {
        let equity = try equity([
            "equity": "-10.0001", "owned_percent": "-1", "loan_to_value_percent": "101",
            "breakdown": nil, "principal_paid_this_year": nil, "follows_schedule": false,
            "holds_owed": true,
        ])
        #expect(equity.equityWords(values) == "-$10.0001")
        #expect(
            equity.futureNote(values)?.contains(
                "loans without terms held at today’s owed balance") == true)
        #expect(equity.builtFrom(values).isEmpty && equity.principalWords(values) == nil)
    }

    @Test func aBookedChangeOfTheValue() throws {
        let note = try equity([
            "series": [
                ["date": "2026-12-12", "value": "585000.0000", "owed": "421744.7200"],
                ["date": "2027-02-01", "value": "590000.0000", "owed": "420000.0000"],
            ]
        ]).futureNote(values)
        #expect(
            note
                == "Lighter after today: your schedule, booked value changes, value then held at "
                + "$590,000")
        let ended = try equity([
            "series": [["date": "2026-12-12", "value": "585000.0000", "owed": "421744.7200"]]
        ])
        #expect(ended.futureNote(values) == nil)
    }

    @Test func theChartSplitsTheValue() throws {
        let chart = EquityChart(try equity(), values: values)
        #expect(chart.emptyReason == nil && chart.steps.count == 3 && chart.firstStep == 1)
        #expect(chart.bands.map(\.isAhead) == [false, false, true, true])
        #expect(chart.steps[1].card.rows.map(\.label) == ["Value", "Owed"])
        #expect(chart.steps[1].card.rows.map(\.value) == ["$585,000.00", "$421,744.72"])
        #expect(
            chart.summary
                == "Property value split into equity and owed from Mar 24, 2023 through Jan 1, 2047"
        )
        // The owed line ends at nothing.
        #expect(chart.marks.last?.value == .zero)
    }

    @Test func otherCurrenciesHaveNoChart() throws {
        let equity = try equity([
            "series": [], "owed": nil, "equity": nil, "owned_percent": nil, "breakdown": nil,
            "principal_paid_this_year": nil,
        ])
        let chart = EquityChart(equity, values: values)
        #expect(
            chart.emptyReason
                == "The property and its linked loans use different currencies.")
        #expect(equity.equityWords(values) == nil && equity.shareWords(values) == nil)
        #expect(equity.loanWords(values) { _ in "Mortgage" }.first?.lead == "·")
        #expect(chart.steps.isEmpty && chart.marks.isEmpty && chart.bands.isEmpty)
    }

    @Test func theRecordedProperty() async throws {
        let home = try await LoanSamples.read(
            "/accounts/\(LoanSamples.home)/equity", as: Equity.self)
        #expect(home.shareWords(values) == "You own 38% · loan to value 62%")
        #expect(
            home.builtFrom(values).map(\.amount) == [
                "$85,000.00", "$55,295.65", "+$37,500.00", "$0.00", "$177,795.65",
            ])
        #expect(EquityChart(home, values: values).steps.count == 292)
    }
}
