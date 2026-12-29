import PurserKit
import SwiftUI

/// The dates or names under a plot, each centred on its place. The framework's own axis labels are
/// not used: macOS 26 and 27 put the same label in different places.
struct ChartDates: View {
    let model: any ChartModel
    let scale: ChartScale
    let plot: CGRect

    @Environment(\.values) private var values

    var body: some View {
        DateRow {
            ForEach(labels, id: \.place) { label in
                Text(label.text).font(.subheadline).foregroundStyle(ChartTone.secondary.color)
                    .fixedSize()
                    .layoutValue(key: DateRow.Middle.self, value: scale.x(label.place, in: plot))
            }
        }
        .frame(width: plot.maxX, height: ChartScale.dateRow)
        .offset(y: plot.maxY + (model.hasMarkRow ? ChartScale.markRow : 0))
    }

    private var labels: [(place: ChartPlace, text: String)] {
        guard model.isByDay else {
            return model.steps.map { ($0.place, $0.axisLabel ?? $0.card.title) }
        }
        let days = model.steps.compactMap { step in
            if case .day(let day) = step.place { day } else { nil }
        }
        guard let first = days.first, let last = days.last else { return [] }
        let isYears = last.ordinal - first.ordinal > 731
        return ChartGeometry.ticks(from: first, to: last, width: plot.width).map {
            (.day($0), dateLabel($0, isYears: isYears))
        }
    }

    /// "Oct", "Jan 2027", "2026", or a day that starts no month.
    private func dateLabel(_ day: LedgerDay, isYears: Bool) -> String {
        if day.day != 1 { return values.day(day, .monthAndDay) }
        if isYears { return String(day.year) }
        return values.month(day, short: true, year: day.month == 1)
    }
}

extension ChartModel {
    /// Today or a scheduled day is marked under the plot.
    var hasMarkRow: Bool { marks.contains { $0.kind != .extreme } }
}

/// Puts each label's middle at its place, inside the row, and leaves out one that would touch the
/// label before it.
private struct DateRow: Layout {
    struct Middle: LayoutValueKey { static let defaultValue = 0.0 }

    func sizeThatFits(
        proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        var taken = -Double.infinity
        for label in subviews {
            let width = label.sizeThatFits(.unspecified).width
            let x = max(0, min(label[Middle.self] - width / 2, bounds.width - width))
            let fits = x >= taken
            if fits { taken = x + width + 6 }
            // A layout cannot remove a view, only put it out of sight.
            label.place(
                at: CGPoint(x: bounds.minX + (fits ? x : -10_000), y: bounds.midY),
                anchor: .leading, proposal: .unspecified)
        }
    }
}
