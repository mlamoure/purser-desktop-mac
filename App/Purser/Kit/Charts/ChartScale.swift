import PurserKit
import SwiftUI

/// Where a chart's days and amounts are, for the marks and for what lies over them.
struct ChartScale: Equatable {
    /// Room under the plot for today and the scheduled days, above the dates.
    static let markRow = 16.0
    static let dateRow = 18.0
    /// Room at the right for the gain's words.
    static let bracketRoom = 96.0

    let places: ClosedRange<Double>
    let amounts: ClosedRange<Decimal>
    let lowest: Decimal
    let highest: Decimal
    /// The lowest balance is marked, not the most owed: its words go below it.
    let marksLowest: Bool
    let leading: Double
    let trailing: Double

    init(_ model: any ChartModel, height: Double) {
        let points = model.series.flatMap(\.points)
        let xs = points.map { Double($0.place.x) }
        let (first, last) = (xs.min() ?? 0, xs.max() ?? 1)
        if !model.isByDay {
            places = (first - 0.5)...(last + 0.5)
        } else {
            places = first == last ? (first - 1)...(last + 1) : first...last
        }
        var drawn = points.map(\.value.decimal) + model.references.map(\.value.decimal)
        drawn += model.bands.flatMap(\.slices).flatMap { [$0.low.decimal, $0.high.decimal] }
        if model.series.contains(where: { $0.style == .bars }) { drawn.append(0) }
        let isWhole = model.series.contains { $0.style == .stacked }
        if isWhole { drawn = [0, 100] }
        (lowest, highest) = (drawn.min() ?? 0, drawn.max() ?? 0)
        let room = Decimal(8) / 100
        // Room for the words beside the lowest or the highest.
        let words = room + Decimal(24 / max(height, 1))
        let extreme = model.marks.first { $0.kind == .extreme }
        let isLowest = extreme.map { mark in !points.contains { $0.value < mark.value } } ?? true
        marksLowest = isLowest
        amounts =
            isWhole
            ? 0...100
            : ChartGeometry.domain(
                drawn, roomBelow: extreme != nil && isLowest ? words : room,
                roomAbove: extreme != nil && !isLowest ? words : room)
        leading = model.isByDay ? 4 : 0
        trailing = model.bracket != nil ? Self.bracketRoom : model.isByDay ? 8 : 0
    }

    var crossesZero: Bool { lowest < 0 && highest > 0 }

    func x(_ place: ChartPlace, in plot: CGRect) -> Double {
        let share = (Double(place.x) - places.lowerBound) / (places.upperBound - places.lowerBound)
        return plot.minX + leading + share * (plot.width - leading - trailing)
    }

    func y(_ value: Money, in plot: CGRect) -> Double {
        let share = ChartGeometry.position(
            value.decimal - amounts.lowerBound, of: amounts.upperBound - amounts.lowerBound)
        return plot.maxY - share * plot.height
    }
}
