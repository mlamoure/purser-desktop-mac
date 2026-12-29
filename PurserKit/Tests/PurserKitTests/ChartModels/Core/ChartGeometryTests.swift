import Foundation
import Testing

@testable import PurserKit

@Suite struct ChartGeometryTests {
    private func decimal(_ text: String) -> Decimal { Decimal(string: text)! }
    private func ticks(_ first: String, _ last: String, _ width: Double) -> [String] {
        ChartGeometry.ticks(from: LedgerDay(first)!, to: LedgerDay(last)!, width: width).map(\.iso)
    }

    @Test func nearestPrefersTheLaterOfTwoAtOnePlace() {
        let xs = [0.0, 10, 20, 20, 30]
        #expect([19, 4, 6, 99].map { ChartGeometry.nearest(xs, to: $0) } == [3, 0, 1, 4])
        #expect(ChartGeometry.nearest([], to: 1) == nil)
    }

    @Test func aScheduledDayWithinTwelvePointsWins() {
        // A day every 4 points; days 5 (at 20) and 9 (at 36) are scheduled.
        let xs = (0..<20).map { Double($0) * 4 }
        let snap = { ChartGeometry.snap(xs, to: $0, scheduled: [5, 9]) }
        #expect(snap(28) == 9)
        #expect(snap(8) == 5)
        #expect(snap(7) == 2)
        #expect(snap(49) == 12)
        #expect(ChartGeometry.snap(xs, to: 27, scheduled: []) == 7)
        #expect(ChartGeometry.snap([], to: 1, scheduled: [5]) == nil)
    }

    @Test func scheduledStepsStayAtTheEnds() {
        let step = { ChartGeometry.scheduledStep(from: $0, forward: $1, among: [5, 9]) }
        #expect(step(nil, true) == 5 && step(nil, false) == 9)
        #expect(step(0, true) == 5 && step(5, true) == 9 && step(9, true) == 9)
        #expect(step(12, false) == 9 && step(5, false) == 5)
        #expect(ChartGeometry.scheduledStep(from: nil, forward: true, among: []) == nil)
    }

    @Test func dates() {
        #expect(ticks("2026-11-13", "2027-01-12", 600) == ["2026-12-01", "2027-01-01"])
        #expect(ticks("2025-12-26", "2026-12-26", 300).count == 4)
        let years = ticks("2020-03-01", "2026-12-13", 600)
        #expect(years.count == 6 && years.allSatisfy { $0.hasSuffix("-01-01") })
        #expect(ticks("2026-12-02", "2026-12-26", 600) == ["2026-12-02", "2026-12-26"])
        #expect(ticks("2026-12-10", "2027-01-08", 600) == ["2026-12-10", "2027-01-01"])
        #expect(ticks("2026-12-26", "2026-12-26", 600) == ["2026-12-26"])
    }

    @Test func theRoundValueIsTheRoundestThatKeepsClearOfBothEnds() {
        let round = {
            ChartAxis.roundValue(between: decimal($0), and: decimal($1), height: $2)
        }
        #expect(round("14640.00", "18749.99", 120) == decimal("16000"))
        #expect(round("1819.16", "6523.97", 120) == decimal("5000"))
        #expect(round("-0.02", "0.081234", 140) == decimal("0.05"))
        #expect(round("24234.87", "31600", 120) == decimal("28000"))
        #expect(round("0", "100", 40) == nil)
        #expect(round("5", "5", 140) == nil)
        let lines = ChartAxis.lines(low: decimal("14640"), high: decimal("18749.99"), height: 120)
        #expect(lines.map(\.edge) == [.high, .low, .between])
        #expect(lines[0].value == decimal("18749.99"))
        #expect(ChartAxis.lines(low: 5, high: 5, height: 120).count == 1)
    }

    @Test func aLevelLineKeepsOffTheEdges() {
        #expect(ChartGeometry.domain([100, 200]) == 92...208)
        #expect(ChartGeometry.domain([50, 50]) == 45...55)
        #expect(ChartGeometry.domain([0]) == -1...1)
    }

    @Test func budgetBarsShareOneScale() {
        let money = { (text: String) in Money(text)! }
        let bars: [(budget: Money, actual: Money, scheduled: Money?)] = [
            (money("75"), money("105.62"), nil), (money("300"), money("186.40"), money("95")),
        ]
        let scale = BudgetShape.scale(bars)
        #expect(abs(scale - 105.62 / 75) < 1e-4)
        let over = BudgetShape(
            budget: bars[0].budget, actual: bars[0].actual, scheduled: nil, pace: money("37.5"),
            scale: scale)
        #expect(over.actual == 1 && abs(over.budget - 1 / scale) < 1e-9 && over.runsPast)
        #expect(abs(over.pace! - 0.5 / scale) < 1e-9)
        let under = BudgetShape(
            budget: bars[1].budget, actual: bars[1].actual, scheduled: bars[1].scheduled,
            pace: nil, scale: scale)
        #expect(!under.runsPast && under.scheduled > under.actual && under.budget == over.budget)
        // No budget has no track, and anything spent against it fills the bar.
        let none = BudgetShape(
            budget: money("0"), actual: money("5"), scheduled: nil, pace: money("1"), scale: 1.5)
        #expect(none.budget == 0 && none.actual == 1 && none.pace == nil && !none.runsPast)
        #expect(BudgetShape.scale([(money("1"), money("9"), nil)]) == 1.5)
    }
}
