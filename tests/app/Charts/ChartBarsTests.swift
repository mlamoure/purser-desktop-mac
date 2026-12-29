import AppKit
import PurserKit
import SwiftUI
import Testing

/// Bars are on the picture, as tall as their amounts. What a chart says is tested with its model.
@MainActor @Suite struct ChartBarsTests {
    private struct Bars: ChartModel {
        let amounts: [String]
        var title: String { "Bars" }
        var tiles: [ChartTile] { [] }
        var legend: [LegendKey] { [] }
        var summary: String { "Bars." }
        var emptyReason: String? { nil }
        var steps: [ChartStep] {
            amounts.enumerated().map { index, amount in
                ChartStep(
                    place: .bar(index), value: Money(amount)!,
                    card: ChartCard(title: "\(index)", rows: []))
            }
        }
        var series: [ChartSeries] {
            [
                ChartSeries(
                    id: "bars", name: "Bars", points: steps.map { ChartPoint($0.place, $0.value) },
                    style: .bars, tone: .negative)
            ]
        }
    }

    @Test func eachBarIsDrawnAsTallAsItsAmount() throws {
        let model = Bars(amounts: ["100", "50", "0", "100"])
        let size = CGSize(width: 480, height: 160)
        var plot = CGRect.zero
        let marks = ChartMarks(
            model: model, scale: ChartScale(model, height: size.height), size: size,
            plot: Binding(get: { plot }, set: { plot = $0 }))
        let renderer = ImageRenderer(content: marks.frame(width: size.width, height: size.height))
        let picture = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
        /// How many points of each column of pixels are red.
        let heights = (0..<picture.pixelsWide).map { x in
            (0..<picture.pixelsHigh).count { y in
                guard let color = picture.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else {
                    return false
                }
                return color.alphaComponent > 0.5 && color.redComponent > 0.7
                    && color.greenComponent < 0.5
            }
        }
        var bars: [(width: Int, height: Int)] = []
        var isInside = false
        for height in heights {
            if height > 0, isInside {
                bars[bars.count - 1].width += 1
                bars[bars.count - 1].height = max(bars[bars.count - 1].height, height)
            } else if height > 0 {
                bars.append((1, height))
            }
            isInside = height > 0
        }
        try #require(bars.count == 3)
        #expect(bars.allSatisfy { $0.width > 40 }, "\(bars)")
        #expect(abs(bars[0].height - bars[2].height) <= 1)
        #expect(abs(bars[0].height - 2 * bars[1].height) <= 3, "\(bars)")
    }
}
