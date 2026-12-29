import Foundation
import Testing

@testable import PurserKit

/// How investments did, over the synthetic household, without a view.
@MainActor @Suite(.serialized) final class PerformanceModelTests {
    private let session: AppSession
    private let choices: InvestmentChoices

    init() async throws {
        choices = InvestmentChoices(preferences: MemoryDefaults())
        choices.period = .threeMonths
        session = await HoldingsModelTests.household()
    }

    private func open(account: String? = nil) async throws -> PerformanceModel {
        let model = try #require(
            PerformanceModel(account: account, choices: choices, session: session))
        model.start()
        await settle(model)
        return model
    }

    private func settle(_ model: PerformanceModel) async {
        await eventually("the period") {
            model.hasRead && !model.isStale && !model.breakdown.isEmpty
                && !model.breakdownIsStale
                // From the price list, a read of its own; the target mix is on offer without it.
                && model.offered.contains { $0.symbol == "VTI" }
        }
    }

    // MARK: Figures

    @Test func thePeriodStartsWithThreeFigures() async throws {
        let model = try await open()
        #expect(model.figures.map(\.tile.label) == ["Your gain", "Your return", "S&P 500 (SPY)"])
        #expect(model.figures[1].tile.detail == "on the money you had invested")
        #expect(model.figures[2].tile.value.contains("5.36%"))
        #expect(model.figures[2].tile.detail == "you did 7.1 points worse")
        #expect(model.notices.isEmpty)
        #expect(model.accounts.subtitle == "4 accounts" && !model.accounts.isEmpty)
        #expect(model.days?.contains(" – ") == true)
    }

    @Test func benchmarksAreAddedAndRemovedUpToTwo() async throws {
        let model = try await open()
        #expect(model.benchmarks.map(\.symbol) == ["SPY"])
        #expect(model.offered.map(\.symbol) == ["VTI", Values.targetMix])
        model.compare(with: "VTI")
        await eventually("two") { !model.isStale && model.benchmarks.count == 2 }
        #expect(model.offered.isEmpty)
        #expect(model.benchmarks[1].removal == "Stop comparing with VTI")
        model.compare(with: Values.targetMix)
        #expect(choices.benchmarks == ["SPY", "VTI"])
        model.stopComparing(with: "SPY")
        model.stopComparing(with: "VTI")
        #expect(choices.benchmarks == [])
        await eventually("none") {
            !model.isStale && model.figures.last?.tile.label == "Against the market"
        }
        #expect(model.figures.last?.tile.value == "—")
        #expect(model.figures.last?.tile.detail == "add something to compare with")
        #expect(model.versusTitle == "vs benchmark")
    }

    @Test func theTargetMixSaysWhyItHasNoFigures() async throws {
        let model = try await open()
        choices.benchmarks = [Values.targetMix]
        await eventually("the notice") { !model.notices.isEmpty && !model.breakdownIsStale }
        #expect(model.notices[0].text == "No target mix for All accounts.")
        #expect(model.notices[0].place == .allocation)
        #expect(
            model.breakdownNote == "The target mix compares the whole scope, not each row.")
        #expect(model.versusTitle == "vs Your target mix")
    }

    // MARK: The period

    @Test func aPeriodClearsTheDaysOfTheirOwn() async throws {
        let model = try await open()
        let accounts = model.accounts
        #expect(!accounts.showsDays && accounts.span == .period(.threeMonths))
        accounts.span = .custom
        #expect(accounts.showsDays && choices.start == nil)
        choices.start = LedgerDay("2026-10-27")
        await eventually("the days") { model.firstDay == LedgerDay("2026-10-27") }
        accounts.span = .period(.threeMonths)
        #expect(choices.start == nil && !accounts.showsDays)
    }

    // MARK: Tables

    @Test func theStepsLeadFromTheFirstValueToTheLast() async throws {
        let model = try await open()
        let steps = model.steps
        #expect(steps.first?.cells[.name]?.text.hasPrefix("Value on ") == true)
        #expect(steps.last?.cells[.amount]?.text == "$84,095.22")
        #expect(steps.filter(\.isTotal).map(\.id) == ["end"] && steps.last?.id == "end")
        #expect(steps.map(\.id).contains("market"))
        #expect(
            steps.allSatisfy { row in
                row.bar.map { 0...1 ~= $0.start && 0...1 ~= $0.end && $0.start <= $0.end } == true
            })
        #expect(steps.last?.bar?.words == "Worth $84,095.22")
        for step in steps where step.id == "added" || step.id == "market" {
            let amount = try #require(step.cells[.amount]?.text)
            let word = amount.hasPrefix("-") ? "Down" : "Up"
            #expect(step.bar?.words == "\(word) \(amount.drop { $0 == "-" || $0 == "+" })")
        }
        #expect(steps[1].anchor?.anchor["kind"]?.stringValue == "performance_breakdown")
    }

    @Test func eachGroupingHasItsRowsAndTheTotal() async throws {
        let model = try await open()
        #expect(model.breakdown.last?.cells[.name]?.text == "Total")
        #expect(model.breakdown.first?.route != nil)
        for grouping in model.groupings {
            model.grouping = grouping
            await eventually("\(grouping)") {
                !model.breakdownIsStale
                    && model.breakdown.first?.anchor?.anchor["by"]?.stringValue
                        == grouping.rawValue
            }
            #expect(model.breakdown.last?.cells[.end]?.text == "$84,095.22")
        }
        #expect(model.breakdown.first?.swatch != nil)
    }

    @Test func anAccountIsBrokenDownByWhatIsInIt() async throws {
        let model = try await open(account: HoldingsModelTests.ira)
        #expect(model.groupings == [.holding, .assetClass])
        #expect(model.accounts.subtitle == nil)
        let row = try #require(model.breakdown.first { $0.route != nil })
        #expect(row.id.hasPrefix("holding:"))
    }
}

/// The words and the places of the figures.
struct PerformanceWordsTests {
    private let values = Values(locale: Locale(identifier: "en_US"), timeZone: .gmt)

    @Test func differencesAreSaidInPoints() {
        #expect(values.difference("1.28") == "you did 1.28 points better")
        #expect(values.difference("-0.40") == "you did 0.4 points worse")
        #expect(values.difference("0.00") == "you did the same")
    }

    @Test func driftIsANumberWithItsSign() {
        #expect(values.driftPoints("3.2") == "+3.2 pts")
        #expect(values.driftPoints("-7.1") == "-7.1 pts")
        #expect(values.driftPoints("0.0") == "0.0 pts")
        #expect(
            values.drift(points: "3.2", value: "12400.00", currency: "USD")
                == "+3.2 pts · +$12,400.00")
        #expect(values.drift(points: nil, value: nil, currency: "USD") == "—")
        #expect(values.shareText("54.0") == "54.0%" && values.shareText(nil) == "—")
    }

    @Test func aRowIsSaidInWords() {
        var row = AnalysisRow<MixColumn>(
            id: "bonds",
            [
                .name: HoldingCell("Bonds"), .share: HoldingCell("14.8%"),
                .drift: HoldingCell("-0.2 pts · -$168.10"), .target: HoldingCell("—"),
            ])
        let titles = MixColumn.allCases.map { (column: $0, title: $0.title) }
        #expect(
            row.spoken(titles)
                == "Bonds, Share 14.8%, Target not known, Drift minus 0.2 points, minus $168.10")
        row.cells[.drift] = HoldingCell("+3.2 pts")
        #expect(row.spoken(titles).hasSuffix("Drift plus 3.2 points"))
    }

    private func bars(_ steps: [(String, String)]) -> [AnalysisBar] {
        PerformanceTables.bars(steps.map { ($0.0, Money($0.1)!) })
    }

    @Test func aStepStartsWhereTheOneBeforeEnded() {
        let bars = bars([("start", "100"), ("added", "100"), ("market", "-50"), ("end", "150")])
        #expect(bars.map(\.start) == [0, 0.5, 0.75, 0])
        #expect(bars.map(\.end) == [0.5, 1, 1, 0.75])
        #expect(bars.map(\.tone) == [.plain, .secondary, .negative, .plain])
    }

    @Test func aValueBelowNothingStaysInTheBar() {
        let bars = bars([("start", "50"), ("market", "-100"), ("end", "-50")])
        #expect(bars.map(\.start) == [0.5, 0, 0] && bars.map(\.end) == [1, 1, 0.5])
    }

    @Test func nothingAtAllHasNoLength() {
        #expect(bars([("start", "0"), ("end", "0")]).allSatisfy { $0.start == 0 && $0.end == 0 })
    }
}
