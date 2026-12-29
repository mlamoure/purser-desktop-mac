import Foundation
import Testing

@testable import PurserKit

/// The words of `LoanSummary.tsx` and `LoanPayoffCard.tsx`, on the web's own figures and on the
/// recorded ones.
@MainActor @Suite struct LoanWordsTests {
    private let values = LoanSamples.values

    @Test func theLineOfTheTerms() async throws {
        #expect(
            try LoanSamples.payoff.loan.facts(values) == [
                "6.375% fixed", "$3,107.41 scheduled monthly",
                "Next due Jan 1, 2027: $2,807.41 required", "Started Mar 2023 · 30 years",
            ])
        let mortgage = try await LoanSamples.read(
            "/accounts/\(LoanSamples.mortgage)/payoff", as: LoanPayoff.self)
        #expect(
            mortgage.facts(values) == [
                "3.25% fixed", "$1,700.00 scheduled monthly",
                "Next due Jan 1, 2027: $1,479.70 required", "Started Jul 2021 · 30 years",
            ])
        #expect(mortgage.securedBy?.name == "Home")
    }

    @Test func anAdjustableLoanWithoutASchedule() async throws {
        let credit = try await LoanSamples.read(
            "/accounts/\(LoanSamples.number(of: "Example Credit Line"))/payoff",
            as: LoanPayoff.self)
        #expect(
            credit.facts(values) == [
                "8% adjustable", "$359.14 required monthly", "Next due Jan 1, 2027",
                "Started Feb 2024 · 10 years", "Next change Feb 1, 2027",
                "Interest only until Jun 1, 2027",
            ])
        #expect(credit.basis(values).hasSuffix("Projected payoff assumes no new draws."))
        let figures = credit.figures(values)
        #expect(figures[2].detail == "On required payments")
        #expect(
            figures[3].detail
                == "On required payments · original date Feb 2032\n"
                + "If the rate rises to its caps · Feb 2032")
        let rows = credit.rows(values)
        #expect(rows.map(\.label) == ["Required payments"])
        #expect(rows[0].balloon == "Balloon of $19,397.08 due Feb 1, 2032")
        #expect(rows[0].against == "—")
        #expect(credit.paidHeading == "Paid per month")
    }

    @Test func theFourFigures() throws {
        let figures = try LoanSamples.payoff.loan.figures(values)
        #expect(
            figures.map(\.label) == [
                "Interest paid to date", "Interest paid in 2026 so far", "Interest still to pay",
                "Projected payoff",
            ])
        #expect(
            figures.map(\.value) == ["$102,470.76", "$27,236.71", "$326,969.99", "Jan 2047"])
        #expect(
            figures[2].detail
                == "On your schedule · about $131,000 less over the life of the loan")
        #expect(figures[3].detail == "On your schedule · original date May 2053")
        let bare = try LoanSamples.payoff.with([
            "interest_still_to_pay": nil, "projected_payoff_on": nil,
            "lifetime_interest_saved": nil, "original_payoff_on": nil,
        ]).loan.figures(values)
        #expect(bare[2].value == "—" && bare[3].value == "—")
        #expect(bare[3].detail == "On your schedule")
    }

    @Test func theComparison() throws {
        let loan = try LoanSamples.scenario().loan
        let rows = loan.rows(values)
        #expect(rows.map(\.label) == ["Required payments", "Your schedule", "What-if"])
        #expect(rows.map(\.paid) == ["$2,807.41", "$3,107.41", "$3,107.41 + $10,000.00 once"])
        #expect(
            rows.map(\.against) == [
                "—", "5 yr 1 mo sooner · $98,976.20 less", "6 yr sooner · $123,323.74 less",
            ])
        // Without a schedule there is no row of one.
        let bare = try LoanSamples.payoff.with(["has_payment_schedule": false]).loan
        #expect(bare.rows(values).map(\.label) == ["Required payments"])
        // Paid every two weeks, it is no month's payment.
        let other = try LoanSamples.payoff.with(["scheduled_cadence": "Every two weeks"]).loan
        #expect(other.paidHeading == "Paid per period")
        #expect(other.facts(values)[1] == "$3,107.41 scheduled every two weeks")
    }

    @Test func aPaymentThatDoesNotCoverTheInterest() throws {
        var row = try #require(LoanSamples.rows.first)
        row = row.with(["balance_grows": true, "projected_payoff_on": nil])
        let loan = try LoanSamples.payoff.with(["comparison": [row]]).loan
        let shown = try #require(loan.rows(values).first)
        #expect(
            shown.warning == "This payment does not cover the interest; the balance grows.")
        #expect(shown.payoff == "—")
    }

    @Test(
        arguments: [
            (
                11, "24347.54",
                "The what-if is 11 months sooner than your schedule and $24,347.54 less interest."
            ),
            (
                14, "8200",
                "The what-if is 1 year 2 months sooner than your schedule and $8,200.00 less interest."
            ),
            (
                -1, "-12.5",
                "The what-if is 1 month later than your schedule and $12.50 more interest."
            ),
            (
                0, "0",
                "The what-if has the same payoff month as your schedule and the same interest."
            ),
            (12, nil, "The what-if is 1 year sooner than your schedule."),
            (nil, "0", "The what-if has the same interest as your schedule."),
            (nil, "50", "The what-if has $50.00 less interest than your schedule."),
            (
                nil, nil,
                "The what-if projects payoff in Feb 2046. Your schedule projects payoff in Jan 2047."
            ),
        ] as [(Int?, String?, String)])
    func whatAWhatIfComesTo(_ months: Int?, _ interest: String?, _ words: String) throws {
        let loan = try LoanSamples.scenario([
            "months_sooner": months.map { .number(Decimal($0)) } ?? nil,
            "interest_less": interest.map { .string($0) } ?? nil,
        ]).loan
        #expect(loan.scenarioSummary(values) == words)
    }

    @Test func noWhatIfNoSentence() throws {
        #expect(try LoanSamples.payoff.loan.scenarioSummary(values) == nil)
    }
}
