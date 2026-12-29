import Foundation
import Testing

@testable import PurserKit

@MainActor @Suite struct PayoffChartTests {
    private let values = LoanSamples.values

    private func chart(_ payoff: JSONValue) throws -> PayoffChart {
        PayoffChart(try payoff.loan, values: values)
    }

    private func card(_ chart: PayoffChart, _ day: String) throws -> [String] {
        let place = ChartPlace.day(LoanSamples.day(day))
        let step = try #require(chart.steps.first { $0.place == place })
        return step.card.rows.map { row in
            [row.label, row.value, row.detail].compactMap(\.self).joined(separator: " | ")
        }
    }

    @Test func upToTodayItIsWhatWasRecordedAgainstTheOriginal() throws {
        let chart = try chart(LoanSamples.payoff)
        #expect(
            try card(chart, "2026-10-31") == [
                "Recorded | $425,000.00 | $97,968.54 interest",
                "Original schedule | $431,000.00 | $84,500.00 interest",
            ])
        // Today is the last recorded day, and the original is where it was.
        #expect(
            try card(chart, "2026-12-12") == [
                "Recorded | $421,744.72 | $102,470.76 interest",
                "Original schedule | $430,000.00 | $86,800.00 interest",
            ])
        #expect(try card(chart, "2023-03-24").first == "Recorded | —")
    }

    @Test func afterTodayItIsEveryWayToGoOn() throws {
        let chart = try chart(LoanSamples.scenario())
        #expect(
            try card(chart, "2027-01-31") == [
                "Your schedule | $420,500.00 | $104,711.28 interest",
                "Required payments | $420,500.00 | $104,711.28 interest",
                "What-if | $420,500.00 | $104,711.28 interest",
                "Original schedule | $430,000.00 | $86,800.00 interest",
            ])
        // Past its payoff a line stays at its end.
        #expect(
            try card(chart, "2052-02-01") == [
                "Your schedule | $0.00 | $429,440.75 interest",
                "Required payments | $0.00 | $528,416.95 interest",
                "What-if | $0.00 | $405,093.21 interest",
                "Original schedule | $430,000.00 | $86,800.00 interest",
            ])
    }

    @Test func aLineWithoutAPayoffSaysNothingPastItsEnd() throws {
        var curves = LoanSamples.curves
        curves["required"] = curves["required"]?.with([
            "projected_payoff_on": nil,
            "points": [LoanSamples.point("2026-12-12", "421744.72", "102470.76")],
        ])
        let chart = try chart(LoanSamples.payoff.with(["curves": .object(curves)]))
        #expect(try card(chart, "2027-01-31")[1] == "Required payments | —")
        #expect(chart.summary.contains("Required payments: projected payoff —."))
    }

    @Test func onlyWhatIsDrawnIsNamed() throws {
        func names(_ payoff: JSONValue) throws -> [String] {
            let chart = try chart(payoff)
            #expect(
                chart.legend(ofInterest: false).map(\.label)
                    == chart.legend(ofInterest: true).map(\.label))
            #expect(chart.series.count == 2 * chart.lines.count)
            return chart.legend(ofInterest: false).map(\.label)
        }
        #expect(
            try names(LoanSamples.payoff) == [
                "Recorded", "Your schedule", "Required payments", "Original schedule",
            ])
        #expect(try names(LoanSamples.scenario()).contains("What-if"))
        #expect(
            try !names(LoanSamples.payoff.with(["has_payment_schedule": false]))
                .contains("Your schedule"))
        // Each line has its own dashes: colour alone tells nobody apart.
        let dashes = try chart(LoanSamples.scenario()).lines.map(\.dash)
        #expect(Set(dashes).count == 5)
    }

    @Test func aPastDayOpensAndTheKeysStartToday() throws {
        let chart = try chart(LoanSamples.payoff)
        let day = LoanSamples.day("2026-11-30")
        #expect(chart.steps.first { $0.place == .day(day) }?.opens == .day(day))
        #expect(chart.steps[chart.firstStep].place == .day(LoanSamples.day("2026-12-12")))
        #expect(chart.steps[chart.firstStep...].allSatisfy { $0.opens == nil })
    }

    /// The chart is drawn anew when only the what-if changes: its days or its words differ.
    @Test func aWhatIfChangesWhatIsSaid() throws {
        let (plain, scenario) = (
            try chart(LoanSamples.payoff), try chart(LoanSamples.scenario())
        )
        #expect(plain.steps != scenario.steps)
        #expect(plain.summary != scenario.summary)
        #expect(plain.marks.count == 5 && scenario.marks.count == 7)
    }

    @Test func aRecordedLoanIsReadToItsEnd() async throws {
        let mortgage = try await LoanSamples.read(
            "/accounts/\(LoanSamples.mortgage)/payoff", as: LoanPayoff.self)
        let chart = PayoffChart(mortgage, values: values)
        #expect(chart.steps.count == 366)
        #expect(
            try card(chart, "2026-12-26").first == "Recorded | $284,704.35 | $56,065.71 interest")
        #expect(chart.emptyReason == nil)
    }
}
