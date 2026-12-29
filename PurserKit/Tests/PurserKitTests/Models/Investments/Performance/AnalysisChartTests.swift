import Foundation
import Testing

@testable import PurserKit

/// What the two charts draw of what the server answered.
struct AnalysisChartTests {
    private let values = Values(locale: Locale(identifier: "en_US"), timeZone: .gmt)

    private func read<T: Decodable>(_ name: String) throws -> T {
        let all = try Coding.decoder.decode(
            [String: JSONValue].self, from: SyntheticBackend.fixture("Analysis/answers"))
        return try Coding.decoder.decode(
            T.self, from: Coding.encoder.encode(try #require(all[name])))
    }

    private func performance(_ query: String) throws -> PerfRead {
        try read("/investments/performance?\(query)")
    }

    private static let two = "benchmark=SPY&benchmark=VTI&chart=true&period=3m"

    @Test func valuesAreDrawnAgainstTheMoneyAdded() throws {
        let read = try performance(Self.two)
        let chart = PerformanceChart(read, mode: .value, currency: "USD", values: values)
        #expect(chart.series.map(\.id) == ["put in", "benchmark 0", "benchmark 1", "own"])
        #expect(chart.series[0].style == .dotted && chart.series[2].style == .dashed)
        #expect(chart.series[3].points.map(\.value) == read.series!.compactMap { Money($0.value) })
        #expect(chart.legend.map(\.swatch) == [LegendKey.Swatch.line, .line, .longDashed, .dashed])
        #expect(chart.legend[1].label == "S&P 500 (SPY), same deposits")
        #expect(chart.bracket?.label.hasSuffix(" gain") == true)
        #expect(chart.steps[0].card.rows.count == 5 && chart.emptyReason == nil)
    }

    @Test func growthIsNotMixedWithMoney() throws {
        let read = try performance(Self.two)
        let chart = PerformanceChart(read, mode: .growth, currency: "USD", values: values)
        #expect(chart.series.map(\.id) == ["benchmark 0", "benchmark 1", "own"])
        #expect(chart.bracket == nil)
        #expect(chart.legend.allSatisfy { $0.label.hasSuffix("%") })
        #expect(chart.steps.last!.card.rows.allSatisfy { $0.value.hasSuffix("%") })
        // As a drawing asks: for any chart.
        let drawn: any ChartModel = chart
        #expect(drawn.axisLabels([Money("5")!], values: values).allSatisfy { $0.hasSuffix("%") })
    }

    @Test func oneDayIsNoLine() throws {
        var read = try performance(Self.two)
        read.series = Array(read.series!.prefix(1))
        for (mode, words) in [
            (PerformanceChartMode.value, "No value in this period."),
            (.growth, "No growth line for this period."),
        ] {
            let chart = PerformanceChart(read, mode: mode, currency: "USD", values: values)
            #expect(chart.emptyReason == words)
        }
    }

    @Test func theMixIsStackedInTheOrderOfTheClasses() throws {
        var history: MixHistoryRead = try read("/investments/allocation/history?period=3m")
        let chart = MixChart(history, currency: "USD", values: values)
        let drawn = chart.series.compactMap { AssetClass(rawValue: $0.id) }
        #expect(drawn == AssetClass.allCases.filter(drawn.contains) && drawn.count > 3)
        #expect(chart.series.allSatisfy { $0.style == .stacked })
        // A part that is missing on a day would move those on top of it.
        #expect(chart.series.allSatisfy { $0.points.count == history.points.count })
        #expect(chart.legend[0].label == "US stocks 47.9%")
        #expect(chart.steps.last?.card.rows[0].value.hasSuffix(" · 47.9%") == true)
        let any: any ChartModel = chart
        #expect(any.axisLabels([Money("0")!, Money("50")!], values: values) == ["0%", "50%"])
        history.points = Array(history.points.prefix(1))
        #expect(
            MixChart(history, currency: "USD", values: values).emptyReason
                == "No mix for this period.")
    }
}
