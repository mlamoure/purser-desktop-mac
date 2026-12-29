import Accessibility
import PurserKit
import SwiftUI

/// The chart for VoiceOver's own chart reading and its audio graph.
struct ChartDescriptor: AXChartDescriptorRepresentable {
    let model: any ChartModel

    /// Where an amount is on the axis that is heard. It is never spoken: the words are the card's.
    private static func position(_ value: Money) -> Double {
        ChartGeometry.position(value.decimal, of: 1)
    }

    func makeChartDescriptor() -> AXChartDescriptor {
        let steps = model.steps
        let positions = steps.map { Self.position($0.value) }
        let spoken = zip(positions, steps).map { ($0, $1.card.rows.first?.spoken ?? "") }
        let words = { (position: Double) in
            spoken.min { abs($0.0 - position) < abs($1.0 - position) }?.1 ?? ""
        }
        let names = steps.map(\.card.title)
        return AXChartDescriptor(
            title: model.title, summary: model.summary,
            xAxis: AXCategoricalDataAxisDescriptor(
                title: model.isByDay ? "Day" : "Name", categoryOrder: names),
            yAxis: AXNumericDataAxisDescriptor(
                title: model.title,
                range: min(positions.min() ?? 0, 0)...max(positions.max() ?? 1, 1),
                gridlinePositions: [], valueDescriptionProvider: words),
            additionalAxes: [],
            series: [
                AXDataSeriesDescriptor(
                    name: model.title, isContinuous: model.isByDay,
                    dataPoints: steps.map { step in
                        AXDataPoint(
                            x: step.card.title, y: Self.position(step.value),
                            label: step.card.spoken)
                    })
            ])
    }

    func updateChartDescriptor(_ descriptor: AXChartDescriptor) {
        let new = makeChartDescriptor()
        descriptor.title = new.title
        descriptor.summary = new.summary
        descriptor.xAxis = new.xAxis
        descriptor.yAxis = new.yAxis
        descriptor.series = new.series
    }
}

extension ChartModel {
    var isByDay: Bool {
        if case .day = steps.first?.place { true } else { false }
    }
}
